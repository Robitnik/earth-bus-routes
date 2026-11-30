"""Tests of the special trips' data (plan 014) in companion/bus_routes_data.py: /v1/pois, the sights' texts and Wikipedia.
python -m unittest discover -s tests -p "test_pois.py" (from the repo root)."""
import http.client
import json
import pathlib
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "companion"))
import bus_routes_data as d  # noqa: E402


def el(i, lat, lon, typ="node", **tags):
    e = {"type": typ, "id": i, "tags": tags}
    if typ == "node":
        e["lat"], e["lon"] = lat, lon
    else:
        e["center"] = {"lat": lat, "lon": lon}
    return e


ANSWER = {"elements": [
    el(1, 50.416, 16.165, "way", name="Zámek Náchod", historic="castle", castle_type="chateau", wikidata="Q1", wikipedia="cs:Zámek Náchod",
       heritage="1", start_date="1566"),
    el(2, 50.45, 16.20, name="Dobrošov", natural="peak", ele="623"),
    el(3, 50.40, 16.15, name="Kostel sv. Vavřince", amenity="place_of_worship", wikidata="Q2", religion="christian"),
    el(4, 50.41, 16.16, name="Kaple", amenity="place_of_worship"),                                # a venue only (no wikidata)
    el(5, 50.43, 16.17, name="Pomník", historic="memorial", wikidata="Q3", description="pomník padlým v 1. světové válce"),
    el(6, 50.415, 16.17, "way", name="ZŠ Plhov", amenity="school"),
    el(7, 50.42, 16.18, name="Hotel U Beránka", tourism="hotel"),
    el(8, 50.40, 16.16, name="Náchod", railway="station"),
    el(9, 50.44, 16.18, "way", name="Stadion", leisure="stadium"),
    el(10, 50.41, 16.162, name="Restaurace Na Rynku", amenity="restaurant"),
    el(11, 50.5, 16.3, name="", historic="castle"),                                                # no name: nothing
]}


class Queries(unittest.TestCase):
    def test_one_request_with_its_own_cap_per_list(self):
        q = d.pois_query(50.4157, 16.1626)
        self.assertTrue(q.startswith("[out:json]"))
        self.assertIn(f"around:{d.SIGHTS_M},50.4157,16.1626", q)
        self.assertIn(f"around:{d.SCHOOLS_M},50.4157,16.1626", q)
        self.assertIn("amenity=school", q)
        self.assertIn("leisure=stadium", q)
        self.assertIn("[wikidata]", q)                       # memorials and churches only with a Wikidata item
        self.assertEqual(q.count("out tags center"), 7)

    def test_cells_share_an_answer(self):
        self.assertEqual(d.pois_key(50.4157, 16.1626), d.pois_key(50.4201, 16.1702))
        self.assertNotEqual(d.pois_key(50.4157, 16.1626), d.pois_key(50.5157, 16.1626))

    def test_kinds_of_sights(self):
        self.assertEqual(d.sight_kind({"historic": "castle"}), "castle")
        self.assertEqual(d.sight_kind({"historic": "castle", "castle_type": "chateau"}), "palace")
        self.assertEqual(d.sight_kind({"historic": "castle", "ruins": "yes"}), "ruins")
        self.assertEqual(d.sight_kind({"tourism": "museum"}), "museum")
        self.assertEqual(d.sight_kind({"amenity": "place_of_worship"}), "church")
        self.assertEqual(d.sight_kind({"natural": "peak"}), "peak")
        self.assertEqual(d.sight_kind({"tourism": "attraction"}), "sight")
        self.assertIsNone(d.sight_kind({"amenity": "school"}))

    def test_years(self):
        self.assertEqual(d.year_of("1566"), 1566)
        self.assertEqual(d.year_of("~1540-05"), 1540)
        self.assertEqual(d.year_of("before 1600"), 1600)
        self.assertIsNone(d.year_of("C14"))
        self.assertIsNone(d.year_of("3000"))


class Slim(unittest.TestCase):
    def setUp(self):
        self.out = json.loads(d.slim_pois(json.dumps(ANSWER), 50.4157, 16.1626))

    def test_sights_best_first_with_what_the_guide_needs(self):
        s = self.out["sights"]
        names = [x["name"] for x in s]
        self.assertEqual(names[0], "Zámek Náchod")
        self.assertNotIn("Kaple", names)
        self.assertNotIn("", names)
        top = s[0]
        self.assertEqual((top["kind"], top["year"], top["wd"], top["wp"], top["heritage"]), ("palace", 1566, "Q1", "cs:Zámek Náchod", True))
        self.assertEqual(top["id"], "w1")
        peak = next(x for x in s if x["kind"] == "peak")
        self.assertEqual(peak["ele"], 623)
        memo = next(x for x in s if x["kind"] == "memorial")
        self.assertTrue(memo["desc"].startswith("pomník"))

    def test_schools_and_venues(self):
        self.assertEqual([x["name"] for x in self.out["schools"]], ["ZŠ Plhov"])
        v = self.out["venues"]
        self.assertEqual({k: [x["name"] for x in v[k]] for k in v}, {
            "church": ["Kaple", "Kostel sv. Vavřince"], "hotel": ["Hotel U Beránka"], "station": ["Náchod"], "stadium": ["Stadion"],
            "hall": ["Restaurace Na Rynku"]})


class Texts(unittest.TestCase):
    def test_first_sentences_without_brackets_or_short_words_cut(self):
        t = ("Zámek Náchod (německy Schloss Nachod) je zámek nad městem. Stojí na místě hradu ze 13. století. "
             "Patří k největším v Čechách a má mnoho dalšího.")
        out = d.first_sentences(t, 100)
        self.assertEqual(out, "Zámek Náchod je zámek nad městem. Stojí na místě hradu ze 13. století.")
        self.assertEqual(d.first_sentences("Kostel sv. Vavřince je barokní. Další věta."), "Kostel sv. Vavřince je barokní. Další věta.")
        long = d.first_sentences("Slovo " * 80, 50)
        self.assertLessEqual(len(long), 51)
        self.assertTrue(long.endswith("."))

    def test_the_guide_names_the_kind_unless_the_name_says_it(self):
        s = {"name": "Náchod", "kind": "castle", "year": 1250}
        self.assertEqual(d.tour_text("cs", s), "Před námi Náchod, hrad. Postaveno roku 1250.")
        s2 = {"name": "Zámek Náchod", "kind": "palace", "heritage": True}
        self.assertEqual(d.tour_text("cs", s2), "Před námi Zámek Náchod. Je to chráněná kulturní památka.")
        self.assertEqual(d.tour_text("cs", s2, "Barokní zámek nad městem."), "Před námi Zámek Náchod. Barokní zámek nad městem.")
        self.assertEqual(d.tour_text("de_AT", {"name": "Hochkar", "kind": "peak", "ele": 1808}),
                         "Vor uns: Hochkar, Gipfel. Höhe 1808 Meter über dem Meer.")
        self.assertEqual(d.tour_text("en_GB", {"name": "Bodiam", "kind": "castle"}), "Coming up: Bodiam, a castle.")
        self.assertEqual(d.tour_text("fi", {"name": "Olavinlinna", "kind": "castle", "year": 1475}), "Olavinlinna.")
        self.assertLessEqual(len(d.tour_text("uk", {"name": "Х" * 400, "kind": "sight"})), d.TOUR_TEXT_MAX)

    def test_wiki_language(self):
        self.assertEqual(d.wiki_lang("de_AT"), "de")
        self.assertEqual(d.wiki_lang("en_GB"), "en")
        self.assertEqual(d.wiki_lang("cs"), "cs")
        self.assertIsNone(d.wiki_lang(""))


class Pois(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.asked = []
        self.svc = d.Service(d.Cache(self.tmp), upstream=lambda q: self.asked.append(q) or json.dumps(ANSWER))
        self.urls = []
        d._wiki["down_until"] = 0.0

    def wiki(self, url):
        self.urls.append(url)
        url = urllib.parse.unquote(url)
        if "wikidata.org" in url:
            return json.dumps({"entities": {"Q2": {"sitelinks": {"cswiki": {"title": "Kostel svatého Vavřince (Náchod)"}}},
                                            "Q3": {"sitelinks": {}}}})
        if "Zámek_Náchod" in url:
            return json.dumps({"type": "standard", "extract": "Zámek Náchod (německy Schloss Nachod) je státní zámek. Stojí nad městem."})
        if "Vavřince" in url:
            return json.dumps({"type": "disambiguation", "extract": "Může být:"})
        raise urllib.error.HTTPError(url, 404, "missing", {}, None)

    def test_sights_get_the_articles_sentences_in_the_countrys_language_and_a_credit(self):
        self.svc.wiki_getter = self.wiki
        text, cached = d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        out = json.loads(text)
        self.assertFalse(cached)
        top = out["sights"][0]
        self.assertEqual(top["say"], "Před námi Zámek Náchod. Zámek Náchod je státní zámek. Stojí nad městem.")
        self.assertEqual(top["credit"], "wikipedia")
        church = next(s for s in out["sights"] if s["name"] == "Kostel sv. Vavřince")
        self.assertEqual(church["credit"], "osm")                       # its article is a list of churches: not read out
        self.assertEqual(out["wiki"]["lang"], "cs")
        self.assertEqual(out["wiki"]["got"], 1)
        self.assertTrue(any("cs.wikipedia.org/api/rest_v1/page/summary/" in u for u in self.urls))
        self.assertTrue(any("sitefilter=cswiki" in u for u in self.urls))
        # the second time: the cell and the articles are on this computer
        n = len(self.urls)
        text2, cached2 = d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        self.assertTrue(cached2)
        self.assertEqual(len(self.urls), n)
        self.assertEqual(len(self.asked), 1)
        self.assertEqual(json.loads(text2)["sights"][0]["say"], top["say"])

    def test_wikipedia_down_is_no_error_and_is_left_alone_for_a_while(self):
        def down(url):
            self.urls.append(url)
            raise urllib.error.URLError("offline")
        self.svc.wiki_getter = down
        out = json.loads(d.find_pois(self.svc, 50.4157, 16.1626, "cs")[0])
        self.assertTrue(out["wiki"]["down"])
        self.assertEqual(len(self.urls), 1)
        self.assertTrue(all(s["credit"] == "osm" for s in out["sights"]))
        self.assertEqual(out["sights"][0]["say"], "Před námi Zámek Náchod. Postaveno roku 1566. Je to chráněná kulturní památka.")
        d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        self.assertEqual(len(self.urls), 1, "the cooldown holds")

    def test_the_endpoint(self):
        self.svc.wiki_getter = self.wiki
        httpd = d.QuietServer(("127.0.0.1", 0), d.make_handler(self.svc, 0))
        port = httpd.server_address[1]
        httpd.RequestHandlerClass = d.make_handler(self.svc, port)
        th = threading.Thread(target=httpd.serve_forever, daemon=True)
        th.start()
        try:
            c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
            c.request("GET", "/v1/pois?lat=50.4157&lon=16.1626&lang=cs", headers={"Host": f"127.0.0.1:{port}"})
            r = c.getresponse()
            body = json.loads(r.read())
            c.close()
            self.assertEqual(r.status, 200)
            self.assertTrue(body["ok"])
            self.assertEqual(body["data"]["lang"], "cs")
            self.assertEqual(body["data"]["schools"][0]["name"], "ZŠ Plhov")
            c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
            c.request("GET", "/v1/info", headers={"Host": f"127.0.0.1:{port}"})
            info = json.loads(c.getresponse().read())
            c.close()
            self.assertIn("pois", info["features"])
            self.assertEqual(info["version"], d.VERSION)
        finally:
            httpd.shutdown()
            httpd.server_close()


GEO = {"query": {"geosearch": [
    {"pageid": 1, "title": "Zámek Náchod", "lat": 50.416, "lon": 16.165, "dist": 300},
    {"pageid": 2, "title": "Dobrošov (hora)", "lat": 50.45, "lon": 16.20, "dist": 5000},
    {"pageid": 3, "title": "Náchod", "lat": 50.4167, "lon": 16.1629, "dist": 10},
    {"pageid": 4, "title": "Hrad Litice", "lat": 50.1, "lon": 16.3, "dist": 9000},
]}}

SPARQL = {"results": {"bindings": [
    {"article": {"value": "https://cs.wikipedia.org/wiki/Z%C3%A1mek_N%C3%A1chod"}, "item": {"value": "http://www.wikidata.org/entity/Q1"},
     "class": {"value": "http://www.wikidata.org/entity/Q751876"}, "herit": {"value": "x"}, "inception": {"value": "1566-01-01T00:00:00Z"}},
    {"article": {"value": "https://cs.wikipedia.org/wiki/Z%C3%A1mek_N%C3%A1chod"}, "item": {"value": "http://www.wikidata.org/entity/Q1"},
     "class": {"value": "http://www.wikidata.org/entity/Q23413"}},
    {"article": {"value": "https://cs.wikipedia.org/wiki/Dobro%C5%A1ov_(hora)"}, "item": {"value": "http://www.wikidata.org/entity/Q5"},
     "class": {"value": "http://www.wikidata.org/entity/Q8502"}, "ele": {"value": "623"}},
    {"article": {"value": "https://cs.wikipedia.org/wiki/N%C3%A1chod"}, "item": {"value": "http://www.wikidata.org/entity/Q9"},
     "class": {"value": "http://www.wikidata.org/entity/Q16560"}},
    {"article": {"value": "https://cs.wikipedia.org/wiki/Hrad_Litice"}, "item": {"value": "http://www.wikidata.org/entity/Q11"},
     "class": {"value": "http://www.wikidata.org/entity/Q751876"}},
    {"article": {"value": "https://cs.wikipedia.org/wiki/Hrad_Litice"}, "item": {"value": "http://www.wikidata.org/entity/Q11"},
     "class": {"value": "http://www.wikidata.org/entity/Q23413"}},
    {"article": {"value": "https://cs.wikipedia.org/wiki/Jinde"}, "item": {"value": "http://www.wikidata.org/entity/Q7"},
     "class": {"value": "http://www.wikidata.org/entity/Q16970"}},
]}}


def photon(kind, n):
    feats = []
    for i in range(n):
        feats.append({"geometry": {"coordinates": [16.16 + i * 0.01, 50.41]},
                      "properties": {"name": f"{kind} {i}", "osm_type": "W", "osm_id": 100 + i, "osm_key": "amenity", "osm_value": kind}})
    feats.append(feats[0])                                        # the same place twice
    return {"features": feats}


class Fallback(unittest.TestCase):
    """Overpass down: the sights from Wikidata, the schools and venues from Photon's reverse geocoder, kept a day."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.overpass = []
        d._pois_state["overpass_down_until"] = 0.0
        d._wiki["down_until"] = 0.0

        def down(q):
            self.overpass.append(q)
            raise RuntimeError("overpass-api.de: HTTP 502")
        self.svc = d.Service(d.Cache(self.tmp), upstream=down)
        self.asked = []

        def sparql(q):
            self.asked.append(("sparql", q))
            return SPARQL

        def geo(url):
            self.asked.append(("geo", url))
            return GEO

        def reverse(url):
            self.asked.append(("photon", url))
            if "school" in url:
                return photon("school", 3)
            if "stadium" in url:
                raise urllib.error.URLError("photon down")
            return photon("venue", 2)
        self.svc.pois_getters = {"sparql": sparql, "reverse": reverse, "geo": geo}
        self.svc.wiki_getter = lambda url: json.dumps({"type": "standard", "extract": "Zámek nad městem. Další věta."})

    def tearDown(self):
        d._pois_state["overpass_down_until"] = 0.0

    def test_the_sights_come_from_wikidata_and_the_rest_from_photon(self):
        out = json.loads(d.find_pois(self.svc, 50.4157, 16.1626, "cs")[0])
        self.assertEqual(out["source"], {"sights": "wikipedia", "schools": "photon", "venues": "photon"})
        names = [s["name"] for s in out["sights"]]
        self.assertEqual(names, ["Zámek Náchod", "Hrad Litice", "Náchod", "Dobrošov"], "one per item, only the articles found round the point, no '(hora)'")
        self.assertEqual(out["sights"][1]["kind"], "castle", "a château and a castle in Wikidata called a castle: a castle")
        self.assertEqual(out["sights"][2]["kind"], "sight", "a town palace is no chateau")
        top = out["sights"][0]
        self.assertEqual((top["kind"], top["wp"], top["year"], top["heritage"], top["id"]), ("palace", "cs:Zámek Náchod", 1566, True, "Q1"))
        self.assertEqual(top["say"], "Před námi Zámek Náchod. Zámek nad městem. Další věta.")
        self.assertEqual(top["credit"], "wikipedia")
        self.assertEqual(out["sights"][3]["ele"], 623)
        self.assertEqual(out["sights"][3]["credit"], "wikipedia")
        self.assertEqual([x["name"] for x in out["schools"]], ["school 0", "school 1", "school 2"])
        self.assertNotIn("stadium", out["venues"], "a failed kind is left out, the others stay")
        self.assertEqual(len(out["venues"]["church"]), 2)
        q = next(a[1] for a in self.asked if a[0] == "sparql")
        self.assertIn("<https://cs.wikipedia.org/wiki/Dobro%C5%A1ov_(hora)>", q, "the article IRIs as Wikidata keeps them")
        self.assertIn("wd:Q23413", q)
        g = next(a[1] for a in self.asked if a[0] == "geo")
        self.assertIn("cs.wikipedia.org/w/api.php", g)
        self.assertIn("gscoord=50.40000%7C16.15000", g)
        self.assertTrue(any("osm_tag=amenity%3Aschool" in a[1] and "radius=15" in a[1] for a in self.asked if a[0] == "photon"))

    def test_overpass_rests_after_a_failure_and_a_whole_answer_is_kept_a_day(self):
        d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        self.assertEqual(len(self.overpass), 1)
        n = len(self.asked)
        d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        self.assertEqual(len(self.overpass), 1, "Overpass rests")
        self.assertGreater(len(self.asked), n, "an answer with a failed part is not kept")
        self.svc.pois_getters["reverse"] = lambda url: photon("venue", 1)
        d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        n = len(self.asked)
        text, cached = d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        self.assertTrue(cached)
        self.assertEqual(len(self.asked), n, "a whole answer is kept")
        _, age = self.svc.cache.get("pois1fb_cs" + d.pois_key(50.4157, 16.1626)[len("pois1"):])
        self.assertIsNotNone(age)
        self.assertEqual(json.loads(text)["source"]["sights"], "wikipedia")

    def test_overpass_back_wins_over_the_way_round(self):
        d.find_pois(self.svc, 50.4157, 16.1626, "cs")
        d._pois_state["overpass_down_until"] = 0.0
        self.svc.upstream = lambda q: json.dumps(ANSWER)
        out = json.loads(d.find_pois(self.svc, 50.4157, 16.1626, "cs")[0])
        self.assertEqual(out["source"]["sights"], "overpass")
        self.assertEqual(out["schools"][0]["name"], "ZŠ Plhov")

    def test_a_sight_without_an_article_text_has_no_osm_credit(self):
        def missing(url):
            raise urllib.error.HTTPError(url, 404, "missing", {}, None)
        self.svc.wiki_getter = missing
        out = json.loads(d.find_pois(self.svc, 50.4157, 16.1626, "cs")[0])
        self.assertEqual({s["credit"] for s in out["sights"]}, {"wikidata"})
        self.assertEqual(out["sights"][0]["say"], "Před námi Zámek Náchod. Postaveno roku 1566. Je to chráněná kulturní památka.")

    def test_a_busy_search_is_asked_again(self):
        answers = [{"error": {"code": "cirrussearch-too-busy-error"}}, GEO]
        out = d.wikipedia_sights(50.4, 16.15, "cs", geo_get=lambda url: answers.pop(0), sparql=lambda q: SPARQL, sleep=lambda s: None)
        self.assertEqual(out[0]["name"], "Zámek Náchod")

    def test_an_error_of_the_geosearch_is_no_empty_place_kept_a_day(self):
        d.WIKI_GEO_TRIES = 1
        self.addCleanup(setattr, d, "WIKI_GEO_TRIES", 3)
        self.svc.pois_getters["geo"] = lambda url: {"error": {"code": "ratelimited"}}
        self.svc.pois_getters["reverse"] = lambda url: photon("venue", 1)
        out = json.loads(d.find_pois(self.svc, 50.4157, 16.1626, "cs")[0])
        self.assertEqual(out["sights"], [])
        self.assertIsNone(self.svc.cache.get("pois1fb_cs" + d.pois_key(50.4157, 16.1626)[len("pois1"):])[0], "not kept")

    def test_nothing_anywhere_is_an_error(self):
        def fail(*a):
            raise urllib.error.URLError("down")
        self.svc.pois_getters = {"sparql": fail, "reverse": fail, "geo": fail}
        with self.assertRaises(RuntimeError):
            d.find_pois(self.svc, 50.4157, 16.1626, "cs")

    def test_the_overpass_budget_of_a_pois_request_is_shorter(self):
        t = [0.0]
        calls = []

        def sender(url, q):
            calls.append(url)
            t[0] += 30
            raise urllib.error.URLError("timeout")
        with self.assertRaises(RuntimeError):
            d.fetch_upstream("q", mirrors=["https://a/x", "https://b/x", "https://c/x"], sender=sender, sleep=lambda s: None,
                             clock=lambda: t[0], budget=d.POIS_OVERPASS_S)
        self.assertEqual(len(calls), 2, "45 s: two tries of 30 s, not three")


if __name__ == "__main__":
    unittest.main()
