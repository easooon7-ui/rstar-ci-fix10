#!/usr/bin/env python3
"""CI 专用 pbxproj 预处理脚本（仅作用于 CI runner 临时生成的 .xcodeproj，不改仓库 project.yml）。

功能：
1. 从主 App target 的 buildPhases 中摘除嵌入 RStarWidgetsExtension.appex 的 PBXCopyFilesBuildPhase 引用，
   保留 PBXTargetDependency 以确保 .appex 仍被编译，随后由 CI 脚本手动嵌入/签名（模拟器）或手动组装 IPA（Release），
   避免 Xcode embeddedBinaryValidationUtility 在未签名构建下报 Couldn't load Info dictionary。
2. mode == "sim" 时额外从 PBXResourcesBuildPhase 摘除 JsBridgeShim.js 自动平铺拷贝，
   由 CI 手动拷入 .app/Resources/JsBridgeShim.js（代码 WebContainerViewController 已支持 inDirectory: "Resources" 查找），
   避免 codesign 将 .app 根目录的 .js 脚本误判为未签名嵌套代码对象（code object is not signed at all In subcomponent: JsBridgeShim.js）。
"""
import io
import os
import re
import sys


def split_top_level_objects(text):
    """返回 [(start, end_inclusive_brace, obj_id, body)]，只匹配 isa 对象赋值块。"""
    pattern = re.compile(r"(?m)^\s*([0-9A-F]{24})\s*/\*[^*]*\*/\s*=\s*\{")
    results = []
    for m in pattern.finditer(text):
        brace_start = text.index("{", m.start())
        depth = 0
        i = brace_start
        in_str = False
        while i < len(text):
            ch = text[i]
            if ch == '"':
                # 处理转义引号
                backslashes = 0
                j = i - 1
                while j >= 0 and text[j] == "\\":
                    backslashes += 1
                    j -= 1
                if backslashes % 2 == 0:
                    in_str = not in_str
            elif not in_str:
                if ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
                    if depth == 0:
                        results.append((m.start(), i, m.group(1), text[m.start():i + 1]))
                        break
            i += 1
    return results


def process_text(text, mode):
    objs = split_top_level_objects(text)
    drop_embed_ids = set()
    drop_shim_ids = set()

    for _s, _e, oid, body in objs:
        if "isa = PBXCopyFilesBuildPhase;" in body and "RStarWidgetsExtension.appex" in body:
            drop_embed_ids.add(oid)
        # 保留 JsBridgeShim.js 正常资源拷贝；CI 仅对 Mach-O 文件签名（不对 bundle 目录跑 codesign），不会触发根目录 JS/PNG 误判
        if False and mode == "sim" and "isa = PBXBuildFile;" in body and "JsBridgeShim.js" in body:
            drop_shim_ids.add(oid)

    def clean_list_block(match):
        block = match.group(0)
        ids_to_drop = drop_embed_ids if match.group(1) == "buildPhases" else drop_shim_ids
        for oid in ids_to_drop:
            block = re.sub(r"\s*" + oid + r"(\s*/\*[^*]*\*/)?\s*,", "", block)
        return block

    # 只清理 buildPhases 与 files 列表中的引用，不动 PBXTargetDependency.dependencies 等其它引用
    new_text = re.sub(
        r"(buildPhases|files)\s*=\s*\([^)]*\);",
        clean_list_block,
        text,
        flags=re.S,
    )
    return new_text, sorted(drop_embed_ids), sorted(drop_shim_ids)


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "sim"
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    pbx_path = sys.argv[2] if len(sys.argv) > 2 else os.path.join(repo_root, "RStarCarControl.xcodeproj", "project.pbxproj")
    with io.open(pbx_path, encoding="utf-8") as f:
        src = f.read()
    out, emb_ids, shim_ids = process_text(src, mode)
    with io.open(pbx_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(out)
    print(f"ci_prepare_pbxproj mode={mode}: removed embed_ids={emb_ids} shim_ids={shim_ids}")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--self-test":
        sample = """// !$*UTF8*$!
{
    objects = {
        AA00000000000000000000BB /* JsBridgeShim.js in Resources */ = {isa = PBXBuildFile; fileRef = CC00000000000000000000DD; };
        AA00000000000000000001BB /* RStarWidgetsExtension.appex in Embed App Extensions */ = {isa = PBXBuildFile; fileRef = CC00000000000000000001DD; };
        CC00000000000000000000DD /* JsBridgeShim.js */ = {isa = PBXFileReference; path = JsBridgeShim.js; };
        EE00000000000000000000FF /* Embed App Extensions */ = {
            isa = PBXCopyFilesBuildPhase;
            files = (
                AA00000000000000000001BB /* RStarWidgetsExtension.appex in Embed App Extensions */,
            );
        };
        EE00000000000000000001FF /* Resources */ = {
            isa = PBXResourcesBuildPhase;
            files = (
                AA00000000000000000000BB /* JsBridgeShim.js in Resources */,
            );
        };
        FF00000000000000000000AA /* RStarCarControl */ = {
            isa = PBXNativeTarget;
            buildPhases = (
                EE00000000000000000000FF /* Embed App Extensions */,
                EE00000000000000000001FF /* Resources */,
            );
            dependencies = (
                DD00000000000000000000EE /* PBXTargetDependency */,
            );
        };
    };
}
"""
        out_sim, emb, shim = process_text(sample, "sim")
        assert len(emb) == 1 and len(shim) == 0, (emb, shim)
        assert "EE00000000000000000000FF /* Embed App Extensions */," not in out_sim, out_sim
        assert "AA00000000000000000000BB /* JsBridgeShim.js in Resources */," in out_sim, out_sim
        assert "EE00000000000000000001FF /* Resources */," in out_sim
        assert "DD00000000000000000000EE /* PBXTargetDependency */," in out_sim
        assert "AA00000000000000000001BB" in out_sim  # 原对象定义保留但不挂载

        out_rel, emb2, shim2 = process_text(sample, "rel")
        assert len(emb2) == 1 and len(shim2) == 0
        assert "EE00000000000000000000FF /* Embed App Extensions */," not in out_rel
        assert "AA00000000000000000000BB /* JsBridgeShim.js in Resources */," in out_rel
        print("self-test PASS")
    else:
        main()
