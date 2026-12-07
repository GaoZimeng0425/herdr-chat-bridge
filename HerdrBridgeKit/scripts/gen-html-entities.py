#!/usr/bin/env python3
"""生成 Swift 源码 `HtmlEntities.swift`（agent-adapters 09）：HTML 的具名实体表，给 omp 提问表单的解析用。

用法（在 HerdrBridgeKit/ 下）：python3 -I scripts/gen-html-entities.py > Sources/HerdrBridgeKit/HtmlEntities.swift

取 HTML 4 的 252 个具名实体（必须带分号）加一批常见的 HTML 5 实体；omp 自己用的是完整的 HTML 解析器，
这里只求模型写表单时用得上的那些对得上——对不上的实体两边显示会差一点，不影响按键（按键只数行）。
"""
import html.entities
import sys

# HTML 5 里常见的、HTML 4 没有的（带分号的写法）
EXTRA = [
    "apos;", "check;", "cross;", "star;", "starf;", "nbsp;",  # nbsp 也在 HTML 4，重复无妨
    "Tab;", "NewLine;", "excl;", "quot;", "amp;", "lt;", "gt;", "lpar;", "rpar;", "comma;", "period;", "colon;",
    "semi;", "bsol;", "plus;", "equals;", "quest;", "num;", "dollar;", "percnt;", "at;", "hash;", "hyphen;",
    "lowbar;", "verbar;", "bsol;", "lbrack;", "rbrack;", "lbrace;", "rbrace;", "Hat;", "ast;", "midast;",
    "hearts;", "clubs;", "diams;", "spades;", "larr;", "uarr;", "rarr;", "darr;", "harr;", "crarr;",
    "ne;", "le;", "ge;", "asymp;", "equiv;", "infin;", "sum;", "prod;", "radic;", "ang;", "perp;", "parallel;",
    "cup;", "cap;", "sub;", "sup;", "sube;", "supe;", "empty;", "forall;", "part;", "exist;", "nabla;",
    "Alpha;", "Beta;", "Gamma;", "Delta;", "Epsilon;", "Zeta;", "Eta;", "Theta;", "Iota;", "Kappa;", "Lambda;",
    "Mu;", "Nu;", "Xi;", "Omicron;", "Pi;", "Rho;", "Sigma;", "Tau;", "Upsilon;", "Phi;", "Chi;", "Psi;", "Omega;",
    "alpha;", "beta;", "gamma;", "delta;", "epsilon;", "zeta;", "eta;", "theta;", "iota;", "kappa;", "lambda;",
    "mu;", "nu;", "xi;", "omicron;", "pi;", "rho;", "sigmaf;", "sigma;", "tau;", "upsilon;", "phi;", "chi;",
    "psi;", "omega;", "Real;", "alefsym;", "wp;", "ell;", "imath;", "jmath;",
]

out = sys.stdout
out.write("import Foundation\n\n")
out.write("/// HTML 的具名实体（`&amp;` → `&`）。生成物，别手改：`python3 -I HerdrBridgeKit/scripts/gen-html-entities.py`。\n")
out.write("/// 只收 HTML 4 的 252 个加一批常见的 HTML 5 实体（都带分号）；数字写法（`&#160;` / `&#xA0;`）单独解。\n")
out.write("enum HtmlEntities {\n\n")
out.write("  /// 每行「名字<制表符>字符」；第一次用到时拆成字典。\n")
out.write("  private static let table: [String: String] = {\n")
out.write("    var table: [String: String] = [:]\n")
out.write("    for line in raw.split(separator: \"\\n\") {\n")
out.write("      guard let tab = line.firstIndex(of: \"\\t\") else { continue }\n")
out.write("      table[String(line[line.startIndex..<tab])] = String(line[line.index(after: tab)...])\n")
out.write("    }\n")
out.write("    return table\n")
out.write("  }()\n\n")
out.write("  /// 名字（不带 `&` 与 `;`）对应的字符；不认识 = nil。\n")
out.write("  static func named(_ name: Substring) -> String? { table[String(name)] }\n\n")
out.write("  private static let raw = \"\"\"\n")
names = sorted(set(html.entities.name2codepoint) | {n[:-1] for n in EXTRA})
for name in names:
    char = html.entities.html5.get(name + ";")
    if char is None:
        continue
    # 一个实体可能展开成两个字符（如 &NotEqualTilde;）；原样写，制表符与反斜杠不会出现在展开里
    if any(c in char for c in "\t\n\\") or '"""' in char:
        continue
    out.write(f"{name}\t{char}\n")
out.write("\"\"\"\n")
out.write("}\n")
