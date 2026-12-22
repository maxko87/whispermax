"""The summary table: which numbers it shows and which app it marks as best."""

import copy
import os
import re
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))

import publish  # noqa: E402


def app(name, waits, average, wrong, dictation, download, ours=False, verdict=None):
    groups = {group: {"median": seconds, "best": seconds} for group, seconds in zip(publish.HEADLINE, waits)}
    score = {"wer": wrong, "by_source": {"dictation": dictation}}
    if verdict:
        score["verdict"] = verdict
    return {"name": name, "version": "1.0", "model": "Model", "ours": ours, "download_mb": download,
            "words_wrong": score, "timing": {"groups": groups, "average": average}}


class ScorecardTest(unittest.TestCase):
    def setUp(self):
        self.data = {"apps": [
            app("Other", [0.100, 0.300, 0.900], 0.400, 6.8, 5.04, 20.0, verdict="better"),
            app("OpenWhispr", [0.130, 0.310, 0.950], 0.450, 12.8, 5.0, 374.0, verdict="worse"),
            app("Ours", [0.120, 0.200, 0.500], 0.250, 7.5, 6.1, 3.5, ours=True),
        ]}

    def test_the_score_is_half_speed_half_accuracy(self):
        # Ours: fastest, and 5.0 against 6.1 words wrong. Other: 250 against 400 ms, and 5.0 against 5.04.
        scores = publish.scores(self.data)
        self.assertEqual([round(value, 1) for value in scores["Ours"]], [100.0, 82.0, 91.0])
        self.assertEqual([round(value, 1) for value in scores["Other"]], [62.5, 99.2, 80.9])

    def test_apps_are_sorted_by_score_even_when_ours_is_not_first(self):
        self.assertEqual([row[0]["name"] for row in publish.ranking(self.data)], ["Ours", "Other", "OpenWhispr"])
        self.data["apps"][2]["words_wrong"]["by_source"]["dictation"] = 20.0
        self.assertEqual([row[0]["name"] for row in publish.ranking(self.data)], ["Other", "OpenWhispr", "Ours"])

    def test_columns_are_score_then_latency_then_accuracy(self):
        columns, _ = publish.scorecard(self.data)
        self.assertEqual([group for group, _, _ in columns],
                         ["Overall"] + ["Latency after a dictation of"] * 4 + ["Accuracy"])
        self.assertEqual([plain for _, _, plain in columns][4:],
                         ["Average latency", "Words wrong"])

    def test_best_is_the_lowest_number_even_when_it_is_not_ours(self):
        _, rows = publish.scorecard(self.data)
        best = {row[0]["name"]: [flag for _, flag in row[1]] for row in rows}
        # Other wins the first latency. Other and OpenWhispr both print 5.0% of words wrong, so both are marked.
        self.assertEqual(best["Ours"], [True, False, True, True, True, False])
        self.assertEqual(best["Other"], [False, True, False, False, False, True])
        self.assertEqual(best["OpenWhispr"], [False, False, False, False, False, True])

    def test_accuracy_is_the_one_on_dictated_messages(self):
        _, rows = publish.scorecard(self.data)
        texts = {row[0]["name"]: [text for text, _ in row[1]] for row in rows}
        self.assertEqual(texts["OpenWhispr"][5], "5.0%")
        self.assertEqual(texts["Ours"], ["91", "120 ms", "200 ms", "500 ms", "250 ms", "6.1%"])

    def test_github_table_groups_the_columns_and_puts_the_best_in_bold(self):
        text = publish.score_github(self.data)
        self.assertNotIn("\n\n", text)  # a blank line would end the HTML block on GitHub
        self.assertIn('<th colspan="1">Overall</th><th colspan="4">Latency after a dictation of</th><th colspan="1">Accuracy</th></tr>', text)
        self.assertIn('<tr><td><b>Ours</b>&nbsp;1.0<br><sub>Model</sub></td><td align="right"><b>91</b></td><td align="right">120&nbsp;ms</td>'
                      '<td align="right"><b>200&nbsp;ms</b></td>', text)
        self.assertIn('<td align="right"><b>5.0%</b></td>', text)

    def test_html_marks_the_best_cells(self):
        table = publish.score_table(self.data)
        self.assertEqual(table.count('class="bm-best"'), 7)
        self.assertIn("<th>App</th>", table)
        self.assertIn('<th colspan="4" class="bm-span bm-split">Latency after a dictation of</th>', table)

    def test_paid_apps_are_ranked_with_the_others_but_never_marked_best(self):
        self.data["published"] = {"paid": [{"name": "Cloud App", "version": "2.0", "where": "cloud", "price": "$9/mo",
                                            "download_mb": 1.0, "ten_seconds_value": 0.4, "wrong": "4.0%", "same_test_wrong": 5.0},
                                           {"name": "Own Use", "version": "3.0", "where": "cloud", "price": "$5/mo",
                                            "download_mb": 2.0, "history": True, "wrong": "2 to 5%", "same_test_wrong": 20.0}],
                                  "anchor": {"wrong": "10.0%"}}
        self.data["history"] = {"groups": {"10": {"median": 0.5}, "20": {"median": 0.6}, "30": {"median": 0.65},
                                           "60": {"median": 0.8}}, "average": 0.64}
        # Half as many words wrong as our model in the shared test counts as 6.1 / 2 = 3.05% on our recordings.
        parts = publish.scores(self.data)
        self.assertEqual([round(value, 1) for value in parts["Cloud App"]], [25.0, 100.0, 62.5])
        self.assertEqual([round(value, 1) for value in parts["Own Use"]], [39.1, 25.0, 32.0])
        table = publish.score_table(self.data)
        self.assertEqual(table.count('class="bm-best"'), 7)
        self.assertEqual([app["name"] for app, _, _ in publish.ranking(self.data)], ["Ours", "Cloud App", "Other", "OpenWhispr", "Own Use"])
        self.assertIn('Cloud App <span class="bm-paid">($9/mo)</span>', table)
        published, own = [cells for _, cells in publish.paid_rows(self.data)]
        self.assertEqual(published, ["63*" if round(parts["Cloud App"][2]) == 63 else "62*", "400 ms*", "\u2013", "\u2013", "\u2013", "4.0%*"])
        self.assertEqual(own, ["32*", "500 ms*", "600 ms*", "800 ms*", "640 ms*", "2 to 5%*"])
        self.assertIn("Cloud&nbsp;App&nbsp;($9/mo)", publish.score_github(self.data))

    def test_accuracy_sentence_names_only_the_clear_differences(self):
        self.assertEqual(publish.accuracy_note(self.data),
                         "On all recordings, Other is clearly more accurate; OpenWhispr is clearly less accurate.")


class PageTest(unittest.TestCase):
    """The real numbers, as published."""

    @classmethod
    def setUpClass(cls):
        cls.data = publish.gather()

    def test_the_race_runs_from_fastest_to_slowest_with_the_blink_in_place(self):
        rows = publish.race_rows(self.data)
        self.assertEqual([row[2] for row in rows], sorted(row[2] for row in rows))
        self.assertEqual(len(rows), len(self.data["apps"]) + len(self.data["published"]["paid"]) + 1)
        self.assertEqual([row[4] for row in rows].count("blink"), 1)

    def test_paid_bars_carry_the_star_that_says_they_were_timed_differently(self):
        for name, _, _, label, kind, _ in publish.race_rows(self.data):
            self.assertEqual(label.endswith("*"), kind == "paid", name)

    def test_the_page_says_at_how_many_lengths_we_are_fastest(self):
        ours = next(app for app in self.data["apps"] if app.get("ours"))
        for group in self.data["config"]["groups"]:
            waits = [app["timing"]["groups"][group]["median"] for app in self.data["apps"]]
            self.assertEqual(min(waits), ours["timing"]["groups"][group]["median"], group)
        self.assertIn("fastest free app at every length we timed", " ".join(text for _, _, _, text in publish.takeaways(self.data)))
        self.assertIn("WhisperMax is the fastest at every length tested.", publish.page(self.data))

    def test_a_length_where_we_are_not_the_fastest_is_named(self):
        data = copy.deepcopy(self.data)
        ours = next(app for app in data["apps"] if app.get("ours"))
        ours["timing"]["groups"]["30"]["median"] = 0.348
        self.assertIn("four of the five lengths", " ".join(text for _, _, _, text in publish.takeaways(data)))
        self.assertIn("at 30 seconds it is fourth of five", publish.page(data))

    def test_the_page_explains_the_score_and_who_chose_it(self):
        text = publish.page(self.data)
        self.assertIn('id="score"', text)
        self.assertIn("We make WhisperMax and picked the half-and-half split.", text)
        self.assertGreater(publish.weight_limit(self.data), 50)

    def test_every_default_app_that_was_timed_but_is_not_listed_stays_out_of_the_other_models(self):
        listed = {app["name"] for app in self.data["apps"]}
        self.assertLessEqual({name for name, _, _, _ in publish.other_model_rows(self.data)}, listed)

    def test_there_is_a_finding_for_each_thing_measured_and_a_verdict(self):
        self.assertEqual([label for label, _, _, _ in publish.takeaways(self.data)], ["Score", "Speed", "Accuracy"])
        self.assertEqual(publish.verdict(self.data), "WhisperMax has the best score, 82 out of 100.")

    def test_only_our_row_in_the_race_is_marked_as_ours(self):
        text = publish.main_race(self.data)
        self.assertEqual(text.count('class="md-tag"'), 1)
        self.assertIn('class="md-row md-ours"', text)

    def test_the_page_says_who_made_it_and_links_only_to_sections_it_has(self):
        text = publish.page(self.data)
        self.assertIn("We make WhisperMax", text)
        for target in set(re.findall(r'href="#([a-z]+)"', text)):
            self.assertIn(f'id="{target}"', text)

    def test_the_old_address_leads_to_the_new_one_and_keeps_the_section(self):
        self.assertIn("location.replace('/micdrop' + location.hash)", publish.redirect())


if __name__ == "__main__":
    unittest.main()
