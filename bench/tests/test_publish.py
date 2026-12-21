"""The summary table: which numbers it shows and which app it marks as best."""

import os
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

    def test_columns_are_latency_then_accuracy_then_download(self):
        columns, _ = publish.scorecard(self.data)
        self.assertEqual([group for group, _, _ in columns],
                         ["Latency after dictation"] * 4 + ["Accuracy (words wrong)"] * 2 + ["Size"])
        self.assertEqual([plain for _, _, plain in columns][3:],
                         ["Average latency", "Words wrong", "Words wrong, dictation", "Download"])

    def test_best_is_the_lowest_number_even_when_it_is_not_ours(self):
        _, rows = publish.scorecard(self.data)
        best = {row[0]["name"]: [flag for _, flag in row[1]] for row in rows}
        # Other wins the first latency and the accuracy over all recordings. On dictation Other and
        # OpenWhispr both print 5.0%, so both are marked.
        self.assertEqual(best["Ours"], [False, True, True, True, False, False, True])
        self.assertEqual(best["Other"], [True, False, False, False, True, True, False])
        self.assertEqual(best["OpenWhispr"], [False, False, False, False, False, True, False])

    def test_the_figure_with_a_note_carries_a_star(self):
        _, rows = publish.scorecard(self.data)
        texts = {row[0]["name"]: [text for text, _ in row[1]] for row in rows}
        self.assertEqual(texts["OpenWhispr"][4], "12.8%*")
        self.assertEqual(texts["Ours"], ["120 ms", "200 ms", "500 ms", "250 ms", "7.5%", "6.1%", "3.5 MB"])

    def test_github_table_groups_the_columns_and_puts_the_best_in_bold(self):
        text = publish.score_github(self.data)
        self.assertNotIn("\n\n", text)  # a blank line would end the HTML block on GitHub
        self.assertIn('<th colspan="4">Latency after dictation</th><th colspan="2">Accuracy (words wrong)</th>'
                      '<th colspan="1">Size</th>', text)
        self.assertIn('<tr><td><b>Ours</b>&nbsp;1.0<br><sub>Model</sub></td><td align="right">120&nbsp;ms</td>'
                      '<td align="right"><b>200&nbsp;ms</b></td>', text)
        self.assertIn('<td align="right"><b>6.8%</b></td>', text)

    def test_html_marks_the_best_cells(self):
        table = publish.score_table(self.data)
        self.assertEqual(table.count('class="bm-best"'), 8)
        self.assertIn("<th>App</th>", table)
        self.assertIn('<th colspan="4" class="bm-span">Latency after dictation</th>', table)

    def test_paid_apps_come_last_and_are_never_marked_best(self):
        self.data["published"] = {"paid": [{"name": "Cloud App", "version": "2.0", "where": "cloud", "price": "$9 a month",
                                            "download_mb": 1.0, "ten_seconds": "0.01 s"},
                                           {"name": "Own Use", "version": "3.0", "where": "cloud", "price": "$5 a month",
                                            "download_mb": 2.0, "history": True}]}
        self.data["history"] = {"groups": {"10": {"median": 0.5}, "20": {"median": 0.6}, "30": {"median": 0.65},
                                           "60": {"median": 0.8}}, "average": 0.64}
        table = publish.score_table(self.data)
        self.assertEqual(table.count('class="bm-best"'), 8)
        self.assertGreater(table.index("Cloud App"), table.index("OpenWhispr"))
        self.assertIn('Cloud App <span class="bm-paid">(paid)</span>', table)
        published, own = [cells for _, cells in publish.paid_rows(self.data)]
        self.assertEqual(published, ["0.01 s\u2021", "\u2013", "\u2013", "\u2013", "\u2013", "\u2013", "1.0 MB"])
        self.assertEqual(own, ["500 ms\u2020", "600 ms\u2020", "800 ms\u2020", "640 ms\u2020", "\u2013", "\u2013", "2.0 MB"])
        self.assertIn("Cloud&nbsp;App&nbsp;(paid)", publish.score_github(self.data))

    def test_accuracy_sentence_names_only_the_clear_differences(self):
        self.assertEqual(publish.accuracy_note(self.data),
                         "Compared with WhisperMax on the same recordings, only Other is clearly more accurate "
                         "and only OpenWhispr clearly less.")


if __name__ == "__main__":
    unittest.main()
