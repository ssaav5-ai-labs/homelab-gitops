import json
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

from rum_journal.server import JournalStore, KEEP_BACKUPS, make_handler


class ServerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.store = JournalStore(Path(self.tmp.name))
        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(self.store))
        self.base = f"http://127.0.0.1:{self.httpd.server_address[1]}"
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.tmp.cleanup()

    def req(self, method, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method=method,
                                   headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(r) as resp:
                return resp.status, resp.read()
        except urllib.error.HTTPError as err:
            return err.code, err.read()

    def test_index_and_health(self):
        status, body = self.req("GET", "/")
        self.assertEqual(status, 200)
        self.assertIn(b"24 Days of Rum", body)
        self.assertIn(b"api/journal", body)
        self.assertEqual(self.req("GET", "/healthz"), (200, b"ok"))

    def test_empty_journal(self):
        status, body = self.req("GET", "/api/journal")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body), {"days": [], "updated": None})

    def test_put_merges_by_day(self):
        self.req("PUT", "/api/journal", {"days": [{"day": 1, "rating": 4}, {"day": 2, "rating": 3}]})
        status, _ = self.req("PUT", "/api/journal", {"days": [{"day": 2, "rating": 5, "notes": "funky"}]})
        self.assertEqual(status, 200)
        days = json.loads(self.req("GET", "/api/journal")[1])["days"]
        self.assertEqual([d["day"] for d in days], [1, 2])
        self.assertEqual(days[0]["rating"], 4)
        self.assertEqual(days[1], {"day": 2, "rating": 5, "notes": "funky"})

    def test_days_sorted_numerically(self):
        self.req("PUT", "/api/journal", {"days": [{"day": 10}, {"day": 2}]})
        days = json.loads(self.req("GET", "/api/journal")[1])["days"]
        self.assertEqual([d["day"] for d in days], [2, 10])

    def test_rejects_bad_payloads(self):
        for body in ({}, {"days": []}, {"days": [{"day": 0}]}, {"days": [{"day": 25}]},
                     {"days": [{"day": "3"}]}, {"days": [{"day": True}]},
                     {"days": [{"day": 1}, {"day": 1}]}, {"days": ["x"]}):
            status, _ = self.req("PUT", "/api/journal", body)
            self.assertEqual(status, 400, body)
        self.assertEqual(json.loads(self.req("GET", "/api/journal")[1])["days"], [])

    def test_backups_rotate(self):
        for i in range(KEEP_BACKUPS + 5):
            self.req("PUT", "/api/journal", {"days": [{"day": 1, "rating": i % 5}]})
        backups = list((Path(self.tmp.name) / "backups").glob("journal-*.json"))
        self.assertEqual(len(backups), KEEP_BACKUPS)

    def test_unknown_path(self):
        self.assertEqual(self.req("GET", "/etc/passwd")[0], 404)
        self.assertEqual(self.req("PUT", "/api/other", {"days": [{"day": 1}]})[0], 404)


if __name__ == "__main__":
    unittest.main()
