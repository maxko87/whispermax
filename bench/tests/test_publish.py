"""The summary table: which numbers it shows and which app it marks as best."""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))

import publish  # noqa: E402


def app(name, waits, speed, download, installed, model, ours=False):
    groups = {group: {"median": seconds, "best": seconds} for group, seconds in zip(publish.HEADLINE, waits)}
    return {"name": name, "version": "1.0", "model": "Model", "ours": ours, "download_mb": download,
            "installed_mb": installed, "model_mb": model, "timing": {"groups": groups, "times_real_time": speed}}


class ScorecardTest(unittest.TestCase):
    def setUp(self):
        self.data = {"apps": [
            app("Other", [0.100, 0.300, 0.900], 90.0, 20.0, 40.0, 483.3),
            app("Ours", [0.120, 0.200, 0.500], 110.0, 3.5, 6.7, 483.3, ours=True),
        ]}

    def test_our_app_comes_first_whatever_its_numbers(self):
        _, rows = publish.scorecard(self.data)
        self.assertEqual([row[0]["name"] for row in rows], ["Ours", "Other"])

    def test_best_is_the_lowest_wait_and_size_and_the_highest_speed(self):
        columns, rows = publish.scorecard(self.data)
        best = {row[0]["name"]: [flag for _, flag in row[1]] for row in rows}
        titles = [plain for _, _, plain in columns]
        self.assertEqual(titles[3], "Overall")
        # Other wins only the first wait; the speech models print the same figure, so both are marked.
        self.assertEqual(best["Other"], [True, False, False, False, False, False, True])
        self.assertEqual(best["Ours"], [False, True, True, True, True, True, True])

    def test_markdown_puts_the_best_numbers_in_bold(self):
        text = publish.score_markdown(self.data)
        self.assertIn("| **Ours**&nbsp;1.0<br><sub>Model</sub> | 120&nbsp;ms | **200&nbsp;ms** | **500&nbsp;ms** | **110x** |", text)
        self.assertIn("| Other&nbsp;1.0<br><sub>Model</sub> | **100&nbsp;ms** | 300&nbsp;ms |", text)

    def test_html_marks_the_best_cells(self):
        table = publish.score_table(self.data)
        self.assertEqual(table.count('class="bm-best"'), 8)
        self.assertIn("<th>App</th>", table)


if __name__ == "__main__":
    unittest.main()
