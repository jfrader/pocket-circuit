import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class CarDescriptionTests(unittest.TestCase):
    def assert_description(self, text):
        self.assertTrue(text.strip(), "car description must not be empty")
        self.assertNotRegex(text, r"[%{}\[\]<>$]", "unresolved token or raw percentage")
        self.assertNotRegex(
            text.lower(),
            r"\b(?:placeholder|todo|tbd|lorem|identity|personality|demeanor)\b",
            "unfinished copy or abstract generator prose",
        )

    def test_every_handling_line_and_shipped_car_has_distinct_finished_copy(self):
        generator = (ROOT / "scripts/vendor/procedural_2d/procedural_car_generator.gd").read_text()
        catalog_path = re.search(r'const CATALOG_PATH := "res://([^"]+)"', generator)
        self.assertIsNotNone(catalog_path)
        catalog = json.loads((ROOT / catalog_path[1]).read_text())
        descriptions = []
        for car_type in catalog["types"].values():
            self.assertTrue(car_type["handling"])
            for handling in car_type["handling"]:
                with self.subTest(handling=handling["id"]):
                    self.assert_description(handling["description"])
                descriptions.append(handling["description"])

        shipped = (ROOT / "data/championship/catalog.gd").read_text()
        vehicles = shipped.split("const VEHICLES := [", 1)[1].split("\n]", 1)[0]
        ids = re.findall(r'"id": "([^"]+)"', vehicles)
        strengths = re.findall(r'"strength": "([^"]*)"', vehicles)
        tradeoffs = re.findall(r'"tradeoff": "([^"]*)"', vehicles)
        self.assertTrue(ids)
        self.assertEqual(len(ids), len(strengths))
        self.assertEqual(len(ids), len(tradeoffs))
        for vehicle_id, strength, tradeoff in zip(ids, strengths, tradeoffs):
            with self.subTest(vehicle=vehicle_id):
                self.assert_description(strength)
                self.assert_description(tradeoff)
            descriptions.append(strength + ". " + tradeoff)

        normalized = [" ".join(text.lower().split()) for text in descriptions]
        self.assertEqual(len(normalized), len(set(normalized)), "duplicate car descriptions")

    def test_copy_check_rejects_bad_samples(self):
        for sample in (
            "", "   ", "Grip +12%", "Turns {direction}", "Turns %s",
            "Turns [direction]", "Turns <direction>", "Turns $direction",
            "TODO", "A lively rear-biased identity intended for expressive driving.",
        ):
            with self.subTest(sample=sample), self.assertRaises(AssertionError):
                self.assert_description(sample)


if __name__ == "__main__":
    unittest.main()
