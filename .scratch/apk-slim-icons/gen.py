#!/usr/bin/env python3
"""Turn the handful of AndroidX material-icons-extended icons this app uses into Kotlin
ImageVector definitions with SVG path strings.

Reads the library's Kotlin sources (sources jar of the exact version the app compiled
against), one file per icon, each of the shape

    materialIcon(name = "Rounded.X") { materialPath(...) { moveTo(..) ... } ... }

and writes a Kotlin file where every path becomes one `path("...")` string.

Usage: gen.py <sources root[:sources root…]> <output.kt> <Style.Name> [<Style.Name> ...]
Each sources root is an extracted sources jar; an icon's file is looked up in every root.
Fails loudly on anything it does not recognise, rather than guessing.
"""
import re
import sys
from pathlib import Path

# PathBuilder call -> SVG path command letter. Same letter, same arguments.
COMMANDS = {
    "moveTo": "M",
    "moveToRelative": "m",
    "lineTo": "L",
    "lineToRelative": "l",
    "horizontalLineTo": "H",
    "horizontalLineToRelative": "h",
    "verticalLineTo": "V",
    "verticalLineToRelative": "v",
    "curveTo": "C",
    "curveToRelative": "c",
    "reflectiveCurveTo": "S",
    "reflectiveCurveToRelative": "s",
}

HEADER = '''package dev.local.herdrchat.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.dp

/**
 * 从 AndroidX 图标库（material-icons-core / material-icons-extended 1.7.8）搬进来的图标矢量（路径数据，
 * Apache-2.0，The Android Open Source Project）。
 *
 * 应用一共只用 31 枚 Material 图标，全部在这里。原先依赖的全量图标库 material-icons-extended 有 10660 枚、
 * 要占约 24 MB 代码，而 material3 本身并不带任何图标库——为了 31 枚背上它不值，所以不再依赖图标库
 * （2026-12-20 用户定「砍」）。路径数据是从库里的源码转写来的（画路径的调用串转成 SVG 路径字符串），
 * 和库里原来那一枚逐节点相同。
 *
 * 以后要加图标：照这里的办法，从 AndroidX 图标库同一个版本的源码包里搬那一枚，别引图标库。
 * 只经 [HerdrIcons] 用，组合代码不直接拿。
 */
internal object IconVectors {
'''

FOOTER = '''}

/** 24dp 见方、24 × 24 视口，和 AndroidX 图标库的 materialIcon 同一套参数；[autoMirror] 的在从右到左的布局里左右翻转。 */
private fun glyph(name: String, autoMirror: Boolean = false, build: ImageVector.Builder.() -> Unit): ImageVector =
    ImageVector.Builder(
        name = name,
        autoMirror = autoMirror,
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    ).apply(build).build()

/**
 * 一条实心路径：黑色填充（上色交给 Icon 的 tint），数据是 SVG 路径字符串。
 * 描边那几个参数照搬库里 materialPath 的默认值（图标本身不描边，带着只为和原来那枚逐节点相同）。
 */
private fun ImageVector.Builder.path(data: String, fillAlpha: Float = 1f, pathFillType: PathFillType = PathFillType.NonZero) {
    addPath(
        pathData = PathParser().parsePathString(data).toNodes(),
        fill = SolidColor(Color.Black),
        fillAlpha = fillAlpha,
        stroke = null,
        strokeAlpha = 1f,
        strokeLineWidth = 1f,
        strokeLineJoin = StrokeJoin.Bevel,
        strokeLineMiter = 1f,
        pathFillType = pathFillType,
    )
}
'''

CALL = re.compile(r"^\s*([a-zA-Z]+)\((.*)\)\s*$")
ICON = re.compile(r'materialIcon\(\s*name\s*=\s*"([^"]+)"\s*(?:,\s*autoMirror\s*=\s*(\w+)\s*)?\)\s*\{', re.S)
PATH = re.compile(r"^\s*materialPath(?:\((.*)\))?\s*\{")
MATERIAL_PATH_DEFAULTS = {"fillAlpha": "1f", "strokeAlpha": "1f"}
PATH_FILL_TYPES = {"EvenOdd": "PathFillType.EvenOdd", "NonZero": "PathFillType.NonZero"}


def number(token):
    token = token.strip()
    if not re.fullmatch(r"-?\d+(\.\d+)?f", token):
        raise SystemExit(f"unexpected number literal {token!r}")
    return token[:-1]


def convert_call(name, args):
    if name == "close":
        if args.strip():
            raise SystemExit(f"close() with arguments: {args!r}")
        return "Z"
    if name not in COMMANDS:
        raise SystemExit(f"unsupported builder call {name!r}")
    numbers = [number(a) for a in args.split(",")] if args.strip() else []
    return COMMANDS[name] + " ".join(numbers)


def parse(source):
    """-> (icon name, autoMirror, [(path string, {materialPath arg: value})])"""
    icon = ICON.search(source)
    if not icon:
        raise SystemExit("no materialIcon(name = ...) block")
    paths = []
    current = None
    args = {}
    for line in source.splitlines()[(source[: icon.end()] + "\n").count("\n") :]:
        stripped = line.strip()
        path_header = PATH.match(line)
        if path_header:
            args = {}
            for part in (path_header.group(1) or "").split(","):
                if not part.strip():
                    continue
                key, value = [p.strip() for p in part.split("=")]
                if key not in ("fillAlpha", "pathFillType"):
                    raise SystemExit(f"unsupported materialPath argument {key!r}")
                args[key] = value
            current = []
        elif stripped == "}" and current is not None:
            paths.append((" ".join(current), args))
            current = None
        elif current is not None:
            call = CALL.match(line)
            if not call:
                raise SystemExit(f"unexpected line inside materialPath: {line!r}")
            current.append(convert_call(call.group(1), call.group(2)))
        elif stripped.startswith("}"):
            break  # end of the materialIcon block
        elif stripped:
            raise SystemExit(f"unexpected line in materialIcon block: {line!r}")
    if not paths:
        raise SystemExit("no materialPath block")
    auto_mirror = icon.group(2)
    if auto_mirror not in (None, "true"):
        raise SystemExit(f"{icon.group(1)}: unexpected autoMirror = {auto_mirror}")
    return icon.group(1), auto_mirror == "true", paths


def kdoc_name(style_dot_name):
    """Rounded.Bolt -> Bolt; a vendored name never collides with another style's same glyph here."""
    return style_dot_name.split(".")[-1]


def main():
    roots, out, *wanted = sys.argv[1:]
    if not wanted:
        raise SystemExit(__doc__)
    roots = roots.split(":")
    blocks = []
    for spec in wanted:
        parts = spec.split(".")
        style = "automirrored/" + parts[1].lower() if parts[0] == "AutoMirrored" else parts[0].lower()
        relative = Path("commonMain/androidx/compose/material/icons") / style / f"{parts[-1]}.kt"
        candidates = [Path(r) / relative for r in roots if (Path(r) / relative).exists()]
        if not candidates:
            raise SystemExit(f"{spec}: no source file {relative} under any root")
        icon_name, auto_mirror, paths = parse(candidates[0].read_text())
        if icon_name != spec:
            raise SystemExit(f"{spec}: source declares {icon_name}")
        mirror = ", autoMirror = true" if auto_mirror else ""
        lines = [f"    /** {spec}{'（从右到左的布局里左右翻转）' if auto_mirror else ''} */", f"    val {kdoc_name(spec)}: ImageVector by lazy {{", f"        glyph(\"{spec}\"{mirror}) {{"]
        for data, args in paths:
            extra = ""
            if args.get("fillAlpha", "1f") != "1f":
                extra += f", fillAlpha = {args['fillAlpha']}"
            if args.get("pathFillType", "NonZero") != "NonZero":
                extra += f", pathFillType = {PATH_FILL_TYPES[args['pathFillType']]}"
            lines.append(f"            path(\"{data}\"{extra})")
        lines += ["        }", "    }"]
        blocks.append("\n".join(lines))
        print(f"{spec}{auto_mirror and ' [autoMirror]' or ''}: {len(paths)} path(s), {sum(len(d) for d, _ in paths)} chars of path data")
    Path(out).write_text(HEADER + "\n" + "\n\n".join(blocks) + "\n" + FOOTER)


if __name__ == "__main__":
    main()
