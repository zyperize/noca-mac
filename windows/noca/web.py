"""Web search and page reading over plain HTTPS. Pages are data: nothing on them is run or clicked."""
import http.client
import ipaddress
import socket
import urllib.parse
import urllib.request
from html.parser import HTMLParser

STRONG = ("wikipedia.org britannica.com reuters.com apnews.com bbc.com bbc.co.uk nytimes.com theguardian.com npr.org nasa.gov "
          "who.int mayoclinic.org clevelandclinic.org nih.gov cdc.gov developer.mozilla.org docs.python.org learn.microsoft.com "
          "support.microsoft.com github.com stackoverflow.com imdb.com rottentomatoes.com timeanddate.com weather.com "
          "accuweather.com consumerreports.org rtings.com lonelyplanet.com tripadvisor.com skyscanner.net kayak.com "
          "booking.com expedia.com arstechnica.com theverge.com wired.com investopedia.com healthline.com").split()
WEAK = "pinterest.com quora.com facebook.com instagram.com tiktok.com twitter.com x.com reddit.com medium.com linkedin.com youtube.com".split()


class Blocked(ValueError):
    pass


def _public(address):
    ip = ipaddress.ip_address(address.split("%")[0])
    ip = getattr(ip, "ipv4_mapped", None) or ip
    return ip.is_global and not ip.is_multicast


def allowed(url, resolve=True):
    """Return the URL if it is public http(s) without credentials, else raise."""
    if len(url) > 4000 or any(c <= " " or c == "\\" for c in url):
        raise Blocked("That address has spaces or characters I don’t accept.")
    parts = urllib.parse.urlsplit(url)
    host = (parts.hostname or "").rstrip(".")
    if parts.scheme not in ("http", "https") or not host or parts.username is not None or parts.password is not None:
        raise Blocked("I only open public http and https addresses without passwords in them.")
    if host == "localhost" or host.endswith((".localhost", ".local", ".internal", ".lan", ".home.arpa")):
        raise Blocked("Local addresses are not allowed.")
    try:
        ipaddress.ip_address(host)
        literal = True
    except ValueError:
        literal = False
    if literal and not _public(host):
        raise Blocked("Local addresses are not allowed.")
    if not literal and ("." not in host or host.rsplit(".", 1)[1].isdigit() or host.rsplit(".", 1)[1].startswith("0x")):
        raise Blocked("That is not a public website name.")
    if resolve and not literal:
        if not all(_public(a[4][0]) for a in socket.getaddrinfo(host, None)):
            raise Blocked("That name points at a local address.")
    return url


def _checked(base):
    class Connection(base):
        def connect(self):
            super().connect()  # test the address we actually reached, so DNS cannot change between check and use
            if not _public(self.sock.getpeername()[0]):
                self.close()
                raise Blocked("That name points at a local address.")
    return Connection


class _HTTP(urllib.request.HTTPHandler):
    def http_open(self, req):
        return self.do_open(_checked(http.client.HTTPConnection), req)


class _HTTPS(urllib.request.HTTPSHandler):
    def https_open(self, req):
        return self.do_open(_checked(http.client.HTTPSConnection), req)


class _Redirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        allowed(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def fetch(url):
    """(final url, text body). No proxies, no ftp/file handlers, 2 MB cap."""
    # ponytail: ignores system proxies; honour them only with a way to still refuse local targets.
    opener = urllib.request.OpenerDirector()
    for handler in (_HTTP(), _HTTPS(), _Redirect(), urllib.request.HTTPDefaultErrorHandler(), urllib.request.HTTPErrorProcessor()):
        opener.add_handler(handler)
    request = urllib.request.Request(allowed(url), headers={"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)"})
    with opener.open(request, timeout=15) as reply:
        kind = reply.headers.get_content_type()
        if not (kind.startswith("text/") or kind == "application/xhtml+xml"):
            raise Blocked("That address is not a text page.")
        raw = reply.read(2_000_000)
        return reply.geturl(), raw.decode(reply.headers.get_content_charset() or "utf-8", "replace")


class _Text(HTMLParser):
    SKIP = {"script", "style", "noscript", "template", "svg", "nav", "footer"}

    def __init__(self):
        super().__init__()
        self.out, self.depth = [], 0

    def handle_starttag(self, tag, attrs):
        self.depth += tag in self.SKIP

    def handle_endtag(self, tag):
        self.depth -= tag in self.SKIP and self.depth > 0

    def handle_data(self, data):
        if not self.depth and data.strip():
            self.out.append(" ".join(data.split()))


def page_text(html):
    parser = _Text()
    parser.feed(html)
    return "\n".join(parser.out)[:60_000]


class _Results(HTMLParser):
    """DuckDuckGo's HTML results. Ad blocks carry the class result--ad and are skipped."""

    def __init__(self):
        super().__init__()
        self.hits, self.ad, self.field = [], False, None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        classes = (attrs.get("class") or "").split()
        if "result" in classes:
            self.ad = "result--ad" in classes
        if tag != "a" or self.ad:
            return
        if "result__a" in classes:
            url = attrs.get("href") or ""
            url = "https:" + url if url.startswith("//") else url
            parts = urllib.parse.urlsplit(url)
            if (parts.hostname or "").endswith("duckduckgo.com"):
                url = urllib.parse.parse_qs(parts.query).get("uddg", [""])[0]
            try:
                allowed(url, resolve=False)
            except ValueError:
                return
            self.hits.append({"url": url, "title": "", "snippet": ""})
            self.field = "title"
        elif "result__snippet" in classes and self.hits:
            self.field = "snippet"

    def handle_endtag(self, tag):
        if tag == "a":
            self.field = None

    def handle_data(self, data):
        if self.field and self.hits:
            self.hits[-1][self.field] += data


def parse_results(html):
    parser = _Results()
    parser.feed(html)
    return parser.hits[:8]


def host(url):
    return (urllib.parse.urlsplit(url).hostname or "").removeprefix("www.")


def _score(hit, query, index):
    name = host(hit["url"])
    on = lambda sites: any(name == s or name.endswith("." + s) for s in sites)
    score = (8 - index) * 0.5 + 6 * on(STRONG) - 5 * on(WEAK)
    score += 5 if name.endswith((".gov", ".edu")) else 1 if name.endswith(".org") else 0
    words = [w for w in query.lower().split() if len(w) > 2]
    text = (hit["title"] + " " + hit["snippet"] + " " + name).lower()
    return score + (6 * sum(w in text for w in words) / len(words) if words else 0)


def best(hits, query):
    return max(range(len(hits)), key=lambda i: _score(hits[i], query, i))


def search_url(query):
    return "https://html.duckduckgo.com/html/?" + urllib.parse.urlencode({"q": query})


def search(query):
    return parse_results(fetch(search_url(query))[1])
