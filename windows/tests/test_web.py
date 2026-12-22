import socket
import unittest
from unittest import mock

import common  # noqa: F401
import web


class Urls(unittest.TestCase):
    def test_refused(self):
        for url in ("file:///C:/x", "javascript:alert(1)", "ftp://example.com", "http://localhost:8080", "http://127.0.0.1",
                    "http://2130706433/", "http://0x7f.0.0.1/", "http://127.1/", "http://[::1]/", "http://[::ffff:127.0.0.1]/",
                    "http://10.0.0.1", "http://169.254.169.254/", "http://router", "http://nas.local/",
                    "https://user:pw@example.com", "https://@example.com", "http://exa mple.com", "http://a.com\\@127.0.0.1/"):
            with self.assertRaises(web.Blocked, msg=url):
                web.allowed(url, resolve=False)

    def test_public_name_pointing_at_loopback(self):
        with mock.patch.object(socket, "getaddrinfo", return_value=[(0, 0, 0, "", ("127.0.0.1", 0))]):
            with self.assertRaises(web.Blocked):
                web.allowed("https://example.com")

    def test_public(self):
        self.assertTrue(web.allowed("https://example.com/a?b=1", resolve=False))


class Parsing(unittest.TestCase):
    def test_results_skip_ads_and_local(self):
        html = ('<div class="result result--ad"><a class="result__a" href="https://ad.example.com">Ad</a></div>'
                '<div class="result"><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fen.wikipedia.org%2Fwiki%2FX">'
                'X <b>page</b></a><a class="result__snippet">about x</a></div>'
                '<div class="result"><a class="result__a" href="http://127.0.0.1/">local</a></div>')
        hits = web.parse_results(html)
        self.assertEqual([h["url"] for h in hits], ["https://en.wikipedia.org/wiki/X"])
        self.assertEqual((hits[0]["title"], hits[0]["snippet"]), ("X page", "about x"))

    def test_page_text(self):
        self.assertEqual(web.page_text("<nav>menu</nav><script>x()</script><p>Real  text</p>"), "Real text")


if __name__ == "__main__":
    unittest.main()
