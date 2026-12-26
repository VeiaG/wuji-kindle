"""Дії «на сайті» між запусками апки та перевірка записів: site_steps.py <фаза>. Лише локальна копія"""
import json, os, pathlib, sys
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import seed_local
from seed_local import call
seed_local.base = os.environ["WUJI_BASE"]
users = json.load(open(os.environ["WUJI_USERS"]))
token = {n: call("POST", "/api/users/login", {"email": u["email"], "password": u["password"]})[1]["token"] for n, u in users.items()}
WHO = os.environ.get("WUJI_WHO", "reader")
def book(slug): return call("GET", f"/api/books?limit=1&where[slug][equals]={slug}")[1]["docs"][0]["id"]
def rows(who): return call("GET", f"/api/readProgress?depth=0&limit=100&where[user][equals]={users[who]['id']}", token=token[who])[1]["docs"]
def number(slug, who=WHO):
    return next((r["chapter"] for r in rows(who) if r["book"] == book(slug)), None)
def read(slug, n, who=WHO):
    own = next((r for r in rows(who) if r["book"] == book(slug)), None)
    if own: call("PATCH", "/api/readProgress/" + own["id"], {"chapter": n}, token[who])
    else: call("POST", "/api/readProgress", {"user": users[who]["id"], "book": book(slug), "chapter": n}, token[who])
def check(name, got, want): print("сайт:", "OK  " if got == want else "FAIL", name, got)
def others():
    for who in users:
        if who != WHO: check("чужий прогрес цілий: " + who, next(r["chapter"] for r in rows(who) if r["book"] == book("knyha-a")), BEFORE[who])
# перед кожним run_sync.sh: tests/reset_local.js
BEFORE = {"reader": 12, "other": 3, "boss": 9}
def marks(who=WHO): return call("GET", f"/api/bookmarks?depth=0&limit=100&where[user][equals]={users[who]['id']}", token=token[who])[1]["totalDocs"]
step = sys.argv[1]
if step == "login": check("до входу", number("knyha-a"), BEFORE[WHO])
if step == "launch":
    check("вхід не відкотив прогрес", number("knyha-a"), BEFORE[WHO]); check("закладка з Kindle", marks(), 1); others()
if step == "jump":
    check("наступний розділ відправлено, перечитування ні", number("knyha-a"), BEFORE[WHO] + 1); read("knyha-b", 7)
if step == "read20": read("knyha-a", 20)
if step == "back": check("офлайн ще не відправлено", number("knyha-a"), 20)
if step == "expired": check("черга дійшла", number("knyha-a"), 21); others()
if step == "edit":
    c = call("GET", "/api/bookChapters?limit=1&page=9&depth=0&sort=_bookChapters_chapters_order&where[book.slug][equals]=knyha-b")[1]["docs"][0]
    code = call("PATCH", "/api/bookChapters/" + c["id"], {"title": "Виправлена назва"}, token["boss"])[0]; assert code == 200, code
if step == "wiped": check("тестове не потрапило, видалене зникло", (number("knyha-a"), number("knyha-b")), (None, None))
if step == "end": check("усе лишилось", (number("knyha-a"), number("knyha-b")), (21, 7)); check("закладку прибрано", marks(), 0); others()
