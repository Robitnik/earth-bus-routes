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
            self.assertEqual(info["version"], "0.14.0")
        finally:
            httpd.shutdown()
            httpd.server_close()


if __name__ == "__main__":
    unittest.main()
