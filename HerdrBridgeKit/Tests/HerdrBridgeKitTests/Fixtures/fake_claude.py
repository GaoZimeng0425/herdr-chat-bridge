#!/usr/bin/env python3
"""假 claude：只会 `--version` 和 `plugin validate / marketplace add|remove / install|uninstall`，给 Mods 安装器的测试当
Claude Code。登记文件的位置与写法照票 00 实测（.scratch/mods-live-channel/issues/00-spike-premises.md）：
  install    → plugins/installed_plugins.json 多一项、settings.json 多 enabledPlugins 与 extraKnownMarketplaces 各一条、
               plugins/cache/<marketplace>/<插件>/<版本>/ 放一份副本
  uninstall  → 登记与 enabledPlugins 的那一条去掉；cache 里的副本不删，只多一个 .orphaned_at；全局状态文件
               .claude.json 的 declinedPlugins 里记一条（真 Claude Code 实测如此；install 时再去掉）
  marketplace remove → known_marketplaces.json 与 extraKnownMarketplaces 的那一条去掉
环境变量：
  FAKE_CLAUDE_DIR           登记文件所在目录（相当于 CLAUDE_CONFIG_DIR），必给
  FAKE_CLAUDE_CALLS         每次调用追加一行 JSON（argv），必给
  FAKE_CLAUDE_VERSION       `--version` 报的版本，默认 2.1.332
  FAKE_CLAUDE_FAIL          让某一步失败（退出码 1）：validate / add / install / uninstall / remove
  FAKE_CLAUDE_LEAVE_RESIDUE =1 时卸载后 settings.json 里留着 extraKnownMarketplaces 那一条
"""
import json
import os
import shutil
import sys
import time

# 没给时落进一个临时目录：`--version` 这类不碰登记文件的调用不必给
DIR = os.environ.get("FAKE_CLAUDE_DIR") or os.path.join(os.environ.get("TMPDIR", "/tmp"), "fake-claude-default")
CALLS = os.environ.get("FAKE_CLAUDE_CALLS") or os.path.join(DIR, "calls.jsonl")
VERSION = os.environ.get("FAKE_CLAUDE_VERSION", "2.1.332")
FAIL = os.environ.get("FAKE_CLAUDE_FAIL", "")
LEAVE_RESIDUE = os.environ.get("FAKE_CLAUDE_LEAVE_RESIDUE", "") == "1"

SETTINGS = os.path.join(DIR, "settings.json")
PLUGINS = os.path.join(DIR, "plugins")
KNOWN = os.path.join(PLUGINS, "known_marketplaces.json")
INSTALLED = os.path.join(PLUGINS, "installed_plugins.json")
STATE = os.path.join(DIR, ".claude.json")


def read(path, default):
    try:
        with open(path, encoding="utf8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".fake-claude.tmp"
    with open(tmp, "w", encoding="utf8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    if os.path.exists(path):
        os.chmod(tmp, os.stat(path).st_mode & 0o777)
    os.replace(tmp, path)


def emit(result):
    print(json.dumps(result))


def fail(step):
    sys.stderr.write(f"fake claude: simulated failure at {step}\n")
    emit({"success": False, "error": f"simulated failure at {step}"})
    sys.exit(1)


def main(argv):
    os.makedirs(os.path.dirname(CALLS) or ".", exist_ok=True)
    with open(CALLS, "a", encoding="utf8") as f:
        f.write(json.dumps(argv) + "\n")
    if argv[:1] == ["--version"]:
        print(f"{VERSION} (Claude Code)")
        return 0
    if argv[:1] != ["plugin"]:
        sys.stderr.write(f"fake claude: 不认识的命令 {argv}\n")
        return 2
    sub = argv[1] if len(argv) > 1 else ""
    args = [a for a in argv[2:] if a != "--json"]

    if sub == "validate":
        path = args[0] if args else ""
        ok = os.path.isfile(os.path.join(path, ".claude-plugin", "plugin.json")) or os.path.isfile(
            os.path.join(path, ".claude-plugin", "marketplace.json"))
        if "validate" in FAIL or not ok:
            emit({"valid": False, "path": path})
            return 1
        emit({"valid": True, "path": path})
        return 0

    if sub == "marketplace":
        action, name = (args + ["", ""])[:2]
        known = read(KNOWN, {})
        if action == "add":
            market = read(os.path.join(name, ".claude-plugin", "marketplace.json"), {})
            market_name = market.get("name")
            if "add" in FAIL or not market_name:
                fail("add")
            known[market_name] = {"source": os.path.abspath(name)}
            write(KNOWN, known)
            emit({"success": True, "name": market_name})
            return 0
        if action == "remove":
            if "remove" in FAIL:
                fail("remove")
            known.pop(name, None)
            write(KNOWN, known)
            settings = read(SETTINGS, {})
            if not (LEAVE_RESIDUE and settings.get("extraKnownMarketplaces")):
                settings.get("extraKnownMarketplaces", {}).pop(name, None)
                if "extraKnownMarketplaces" in settings and not settings["extraKnownMarketplaces"]:
                    del settings["extraKnownMarketplaces"]
                write(SETTINGS, settings)
            emit({"success": True})
            return 0

    if sub in ("install", "uninstall"):
        plugin_id = args[0] if args else ""
        plugin, _, market = plugin_id.partition("@")
        installed = read(INSTALLED, {"plugins": {}})
        settings = read(SETTINGS, {})
        if sub == "install":
            known = read(KNOWN, {})
            if "install" in FAIL or market not in known:
                fail("install")
            source = os.path.join(known[market]["source"], "plugins", plugin)
            manifest = read(os.path.join(source, ".claude-plugin", "plugin.json"), {})
            version = manifest.get("version", "0.0.0")
            installed.setdefault("plugins", {})[plugin_id] = {
                "scope": "user", "version": version, "installedAt": int(time.time() * 1000)}
            write(INSTALLED, installed)
            settings.setdefault("enabledPlugins", {})[plugin_id] = True
            settings.setdefault("extraKnownMarketplaces", {})[market] = True
            write(SETTINGS, settings)
            cache = os.path.join(PLUGINS, "cache", market, plugin, version)
            if os.path.isdir(cache):
                shutil.rmtree(cache)
            shutil.copytree(source, cache)
            state = read(STATE, None)
            if state is not None and plugin_id in state.get("declinedPlugins", []):
                state["declinedPlugins"].remove(plugin_id)
                write(STATE, state)
            emit({"success": True, "plugin": plugin_id, "version": version})
            return 0
        if "uninstall" in FAIL or plugin_id not in installed.get("plugins", {}):
            fail("uninstall")
        version = installed["plugins"].pop(plugin_id).get("version", "0.0.0")
        write(INSTALLED, installed)
        settings.get("enabledPlugins", {}).pop(plugin_id, None)
        if "enabledPlugins" in settings and not settings["enabledPlugins"]:
            del settings["enabledPlugins"]
        write(SETTINGS, settings)
        state = read(STATE, {})
        state.setdefault("declinedPlugins", []).append(plugin_id)
        write(STATE, state)
        orphan = os.path.join(PLUGINS, "cache", market, plugin, version)
        if os.path.isdir(orphan):
            with open(os.path.join(orphan, ".orphaned_at"), "w", encoding="utf8") as f:
                f.write(str(int(time.time() * 1000)))
        emit({"success": True})
        return 0

    sys.stderr.write(f"fake claude: 不认识的子命令 {argv}\n")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
