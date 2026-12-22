"""The summary table: which numbers it shows and which app it marks as best."""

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

    def test_our_app_comes_first_whatever_its_numbers(self):
        _, rows = publish.scorecard(self.data)
        self.assertEqual([row[0]["name"] for row in rows], ["Ours", "Other", "OpenWhispr"])

    def test_columns_are_latency_then_accuracy(self):
        columns, _ = publish.scorecard(self.data)
        self.assertEqual([group for group, _, _ in columns],
                         ["Latency after a dictation of"] * 4 + ["Accuracy"])
        self.assertEqual([plain for _, _, plain in columns][3:],
                         ["Average latency", "Words wrong"])

    def test_best_is_the_lowest_number_even_when_it_is_not_ours(self):
        _, rows = publish.scorecard(self.data)
        best = {row[0]["name"]: [flag for _, flag in row[1]] for row in rows}
        # Other wins the first latency. Other and OpenWhispr both print 5.0% of words wrong, so both are marked.
        self.assertEqual(best["Ours"], [False, True, True, True, False])
        self.assertEqual(best["Other"], [True, False, False, False, True])
        self.assertEqual(best["OpenWhispr"], [False, False, False, False, True])

    def test_accuracy_is_the_one_on_dictated_messages(self):
        _, rows = publish.scorecard(self.data)
        texts = {row[0]["name"]: [text for text, _ in row[1]] for row in rows}
        self.assertEqual(texts["OpenWhispr"][4], "5.0%")
        self.assertEqual(texts["Ours"], ["120 ms", "200 ms", "500 ms", "250 ms", "6.1%"])

    def test_github_table_groups_the_columns_and_puts_the_best_in_bold(self):
        text = publish.score_github(self.data)
        self.assertNotIn("\n\n", text)  # a blank line would end the HTML block on GitHub
        self.assertIn('<th colspan="4">Latency after a dictation of</th><th colspan="1">Accuracy</th></tr>', text)
        self.assertIn('<tr><td><b>Ours</b>&nbsp;1.0<br><sub>Model</sub></td><td align="right">120&nbsp;ms</td>'
                      '<td align="right"><b>200&nbsp;ms</b></td>', text)
        self.assertIn('<td align="right"><b>5.0%</b></td>', text)

    def test_html_marks_the_best_cells(self):
        table = publish.score_table(self.data)
        self.assertEqual(table.count('class="bm-best"'), 6)
        self.assertIn("<th>App</th>", table)
        self.assertIn('<th colspan="4" class="bm-span">Latency after a dictation of</th>', table)

    def test_paid_apps_come_last_and_are_never_marked_best(self):
        self.data["published"] = {"paid": [{"name": "Cloud App", "version": "2.0", "where": "cloud", "price": "$9/mo",
                                            "download_mb": 1.0, "ten_seconds_value": 0.01, "wrong": "4.0%"},
                                           {"name": "Own Use", "version": "3.0", "where": "cloud", "price": "$5/mo",
                                            "download_mb": 2.0, "history": True, "wrong": "2 to 5%"}]}
        self.data["history"] = {"groups": {"10": {"median": 0.5}, "20": {"median": 0.6}, "30": {"median": 0.65},
                                           "60": {"median": 0.8}}, "average": 0.64}
        table = publish.score_table(self.data)
        self.assertEqual(table.count('class="bm-best"'), 6)
        self.assertGreater(table.index("Cloud App"), table.index("OpenWhispr"))
        self.assertIn('Cloud App <span class="bm-paid">($9/mo)</span>', table)
        published, own = [cells for _, cells in publish.paid_rows(self.data)]
        self.assertEqual(published, ["10 ms*", "\u2013", "\u2013", "\u2013", "4.0%*"])
        self.assertEqual(own, ["500 ms*", "600 ms*", "800 ms*", "640 ms*", "2 to 5%*"])
        self.assertIn("Cloud&nbsp;App&nbsp;($9/mo)", publish.score_github(self.data))

    def test_accuracy_sentence_names_only_the_clear_differences(self):
        self.assertEqual(publish.accuracy_note(self.data),
                         "Compared with WhisperMax on all recordings, only Other is clearly more accurate "
                         "and only OpenWhispr clearly less.")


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

    def test_the_findings_name_the_length_where_we_do_badly(self):
        self.assertIn("fifth of six at 30 seconds", " ".join(text for _, _, _, text in publish.takeaways(self.data)))

    def test_there_is_a_finding_for_each_thing_measured_and_a_verdict(self):
        self.assertEqual([label for label, _, _, _ in publish.takeaways(self.data)], ["Speed", "Accuracy", "Price"])
        self.assertEqual(publish.verdict(self.data), "Of the free apps, WhisperMax is the fastest and Handy the most accurate.")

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
