"""Чи поводиться сайт так, як розраховує синхронізація. probe_api.py <адреса> <файл із доступами>"""
import json, sys, pathlib, urllib.parse
sys.path.insert(0, str(pathlib.Path(__file__).parent))
from seed_local import call
users = json.load(open(sys.argv[2]))
q = lambda **k: "?" + urllib.parse.urlencode(k["p"])
tok = {}
for n, u in users.items():
    c, d = call("POST", "/api/users/login", {"email": u["email"], "password": u["password"]}); tok[n] = d["token"]
    print("вхід", n, c, sorted(d), "exp", d["exp"], "user", {k: d["user"].get(k) for k in ("nickname", "email")})
c, d = call("POST", "/api/users/login", {"email": users["other"]["email"], "password": "ні"}); print("хибний пароль", c, d)
print("me битий токен", call("GET", "/api/users/me", token="abc"))
c, d = call("GET", "/api/users/me", token=tok["reader"]); print("me", c, sorted(d), (d.get("user") or {}).get("nickname"))
c, d = call("POST", "/api/users/refresh-token", token=tok["reader"]); print("refresh", c, sorted(d), str(d)[:200])
book = call("GET", "/api/books?limit=1&where[slug][equals]=knyha-a")[1]["docs"][0]["id"]
mk = lambda who, n: call("POST", "/api/readProgress", {"user": users[who]["id"], "book": book, "chapter": n}, tok[who])
rec = {}
for who, n in (("reader", 10), ("other", 3), ("boss", 5)):
    c, d = mk(who, n); rec[who] = d["doc"]["id"]; print("створено", who, c)
def patch(who, rid, n):
    p = [("where[and][0][id][equals]", rid), ("where[and][1][chapter][less_than]", n), ("depth", 0)]
    c, d = call("PATCH", "/api/readProgress?" + urllib.parse.urlencode(p), {"chapter": n}, tok[who])
    return c, [(x["chapter"], x["updatedAt"]) for x in d.get("docs", [])], d.get("errors")
print("вперед 12", patch("reader", rec["reader"], 12))
print("назад 7", patch("reader", rec["reader"], 7))
print("чужий запис", patch("reader", rec["other"], 20))
print("адмін свій 9", patch("boss", rec["boss"], 9))
print("без токена", call("PATCH", "/api/readProgress?where[id][equals]=" + rec["other"], {"chapter": 25}))
print("POST без токена", call("POST", "/api/readProgress", {"user": users["other"]["id"], "book": book, "chapter": 9}))
for n, r in rec.items(): print("стан", n, call("GET", f"/api/readProgress/{r}?depth=0", token=tok["boss"])[1]["chapter"])
c, d = call("GET", "/api/readProgress?" + urllib.parse.urlencode([("where[user][equals]", users["boss"]["id"]), ("sort", "-updatedAt"), ("limit", 1000), ("depth", 2), ("select[chapter]", "true"), ("select[book]", "true"), ("select[updatedAt]", "true"), ("populate[books][title]", "true"), ("populate[books][slug]", "true"), ("populate[books][chapterCount]", "true"), ("populate[books][coverImage]", "true"), ("populate[books][genres]", "true")]), token=tok["boss"])
print("список адміна", c, json.dumps(d["docs"], ensure_ascii=False)[:500])
b = lambda m, p="", body=None: call(m, "/api/bookmarks" + p, body, tok["reader"])
print("закладка", b("POST", "", {"user": users["reader"]["id"], "book": book})[0])
call("POST", "/api/bookmarks", {"user": users["other"]["id"], "book": book}, tok["other"])
p = "?" + urllib.parse.urlencode([("where[and][0][user][equals]", users["reader"]["id"]), ("where[and][1][book][equals]", book)])
c, d = b("DELETE", p); print("прибрано", c, len(d.get("docs", [])))
print("чужа закладка лишилась", call("GET", "/api/bookmarks?where[user][equals]=" + users["other"]["id"], token=tok["other"])[1]["totalDocs"])
print("logout", call("POST", "/api/users/logout", {}, tok["other"]), "me після", call("GET", "/api/users/me", token=tok["other"])[1].get("user") is None)
