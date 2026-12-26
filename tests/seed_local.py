"""Тестові дані для ЛОКАЛЬНОЇ копії сайту: seed_local.py <адреса> <файл із доступами>
Книги й розділи кладе mongosh (див. tests/local_site.sh), тут лише користувачі та перевірка запитів."""
import json, secrets, sys, urllib.error, urllib.parse, urllib.request
base = sys.argv[1] if len(sys.argv) > 1 else ""

def call(method, path, body=None, token=None):
    assert any(h in base for h in ("127.0.0.1", "localhost", "172.")), "лише локальна копія"
    req = urllib.request.Request(base + path, method=method, data=json.dumps(body).encode() if body is not None else None,
        headers={"Content-Type": "application/json", **({"Authorization": "JWT " + token} if token else {})})
    try:
        with urllib.request.urlopen(req, timeout=60) as r: return r.status, json.load(r)
    except urllib.error.HTTPError as e: return e.code, json.loads(e.read() or b"{}")

if __name__ == "__main__":
    users = {}
    for name in ("reader", "other", "boss"):
        user = {"email": f"{name}@example.test", "password": secrets.token_urlsafe(12)}
        code, data = call("POST", "/api/users", {**user, "nickname": name})
        assert code == 201, (code, data)
        users[name] = {**user, "id": data["doc"]["id"]}
    json.dump(users, open(sys.argv[2], "w"))
    print("користувачі:", ", ".join(users))
