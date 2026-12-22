import http.client
import json
import unittest

from common import scratch
from remote import Remote


class Api(unittest.TestCase):
    def test_guards(self):
        remote = Remote(lambda text: None if text == "busy" else "did " + text, scratch(self))
        self.assertFalse(remote.file.exists())  # off until started
        remote.start()
        self.addCleanup(remote.stop)
        cfg = json.loads(remote.file.read_text())
        self.assertEqual(remote.server.server_address[0], "127.0.0.1")

        def call(text="hi", **headers):
            headers.setdefault("Authorization", "Bearer " + cfg["token"])
            c = http.client.HTTPConnection("127.0.0.1", cfg["port"], timeout=5)
            c.request("POST", "/run", json.dumps({"text": text}), headers)
            r = c.getresponse()
            return r.status, json.load(r)

        self.assertEqual(call(), (200, {"status": "done", "replies": ["did hi"]}))
        self.assertEqual(call(Authorization="Bearer nope")[0], 401)
        self.assertEqual(call(Origin="http://127.0.0.1")[0], 403)
        self.assertEqual(call(Host="evil.example")[0], 403)
        self.assertEqual(call("busy")[0], 409)
        self.assertEqual(call("")[0], 400)
        remote.stop()
        self.assertFalse(remote.file.exists())


if __name__ == "__main__":
    unittest.main()
