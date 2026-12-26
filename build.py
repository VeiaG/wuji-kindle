"""Збірка «ВуЧи» для Kindle з офіційного релізу KOReader. Запуск: python3 build.py"""
import base64
import hashlib
import shutil
import tempfile
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
NAME = "koreader-kindlehf-v2026.07.1.zip"
URL = "https://github.com/koreader/koreader/releases/download/v2026.07.1/koreader-kindlehf-v2026.07.1.zip"
SHA256 = "3343a916d12f36c01b59df1f65bd83ff5616e6c2a4dfbe919e7fa1400b8b1bbb"

KEEP_PLUGINS = {"autosuspend.koplugin", "autostandby.koplugin", "autowarmth.koplugin"}
KEEP_LANGS = {"uk"}

# Одночасно з KOReader працювати не можна: спільні /var/tmp/koreader.sh та killall reader.lua
GUARD = '''if [ "$(dirname "${0}")" != "/var/tmp" ]; then
    if pidof reader.lua >/dev/null 2>&1; then
        echo "KOReader is already running"
        exit 0
    fi
'''

START = '''else
    -- ВуЧи: одразу останній розділ, інакше головний екран (плагін wuji показує його поверх FileManager)
    local last = require("luasettings"):open(DataStorage:getSettingsDir() .. "/wuji.lua"):readSetting("last_read")
    local path = last and string.format("%s/wuji/books/%s/%05d.html", DataStorage:getDataDir(), last.slug, last.number)
    if path and lfs.attributes(path, "mode") == "file" then
        require("apps/reader/readerui"):showReader(path)
    else
        require("apps/filemanager/filemanager"):showFiles(lfs.currentdir())
    end
    exit_code = UIManager:run()
end
'''

LANG = '''local lang_locale = G_reader_settings:readSetting("language")
if not lang_locale then
    lang_locale = "uk"
    G_reader_settings:saveSetting("language", lang_locale)
end
'''


def replace(path, old, new):
    text = path.read_text(encoding="utf-8")
    if text.count(old) != 1:
        raise SystemExit(f"{path.name}: очікував рівно один збіг, є {text.count(old)}: {old[:60]!r}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def replace_between(path, start, end, new):
    text = path.read_text(encoding="utf-8")
    if text.count(start) != 1 or text.count(end) != 1:
        raise SystemExit(f"{path.name}: не знайдено межі заміни {start[:40]!r}")
    a, b = text.index(start), text.index(end)
    path.write_text(text[:a] + new + text[b:], encoding="utf-8", newline="\n")


def customize(root):
    """Перетворює розпакований KOReader на ВуЧи."""
    replace_between(root / "reader.lua", "elseif directory then\n", "\n-- Exit\n", START)
    replace(root / "reader.lua", 'local lang_locale = G_reader_settings:readSetting("language")\n', LANG)
    # Кольоровий Kindle: без вікна з поясненням посеред першого запуску
    replace_between(root / "reader.lua",
                    '    local InfoMessage = require("ui/widget/infomessage")\n    UIManager:show(InfoMessage:new{\n        text = _("Documents will be',
                    'end\n\n-- Conversely, if color is enabled', "")
    # Свій екран одразу поверх файлів, до першого малювання
    replace(root / "frontend/apps/filemanager/filemanager.lua", "    UIManager:show(file_manager)\n",
            "    UIManager:show(file_manager)\n    file_manager.wuji:showHome()\n")
    replace(root / "frontend/ui/elements/common_info_menu_table.lua",
            "    common_info.ota_update = OTAManager:getOTAMenuTable()\n", "")
    replace(root / "koreader.sh", 'if [ "$(dirname "${0}")" != "/var/tmp" ]; then\n', GUARD)
    for plugin in (root / "plugins").iterdir():
        if plugin.name not in KEEP_PLUGINS:
            shutil.rmtree(plugin)
    for lang in (root / "l10n").iterdir():
        if lang.is_dir() and lang.name not in KEEP_LANGS:
            shutil.rmtree(lang)
    shutil.copytree(HERE / "app/wuji.koplugin", root / "plugins/wuji.koplugin")
    for font in (HERE / "assets/fonts").glob("*.ttf"):
        shutil.copy(font, root / "fonts")
    for text in (HERE / "assets/fonts").glob("OFL-*.txt"):
        shutil.copy(text, root)
    for icon in (HERE / "assets/icons").glob("*.svg"):
        shutil.copy(icon, root / "resources/icons/mdlight")


def release():
    path = HERE / ".cache" / NAME
    if not path.exists():
        path.parent.mkdir(exist_ok=True)
        urllib.request.urlretrieve(URL, path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != SHA256:
        raise SystemExit(f"{path}: контрольна сума не збігається, видали файл і повтори")
    return path


def build():
    out = HERE / "dist/wuji-kindle.zip"
    out.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        with zipfile.ZipFile(release()) as z:
            z.extractall(tmp / "src")
        stage = tmp / "stage"
        shutil.move(tmp / "src/koreader", stage / "wuji")
        customize(stage / "wuji")
        # Значок у бібліотеці Kindle: запуск такий самий, як KPM робить для KOReader
        (stage / "documents").mkdir()
        icon = base64.b64encode((HERE / "assets/cover.png").read_bytes()).decode()
        script = (HERE / "kindle/wuji.sh").read_text(encoding="utf-8")
        (stage / "documents/vuchy.sh").write_text(
            script.replace("# DontUseFBInk\n", f"# Icon: data:image/png;base64,{icon}\n# DontUseFBInk\n"),
            encoding="utf-8", newline="\n")
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(stage.rglob("*")):
                if f.is_file():
                    z.write(f, f.relative_to(stage).as_posix())
    return out


if __name__ == "__main__":
    result = build()
    print(result, round(result.stat().st_size / 1e6, 1), "МБ")
