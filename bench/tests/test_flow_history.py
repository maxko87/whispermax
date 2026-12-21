"""Turning Wispr Flow's history into typical waits per dictation length."""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))

import flow_history  # noqa: E402


class FlowHistoryTest(unittest.TestCase):
    ROWS = [(400, 5), (500, 8), (600, 12), (900, 14.9), (700, 20), (650, 30), (800, 60), (9999, 7.5), (9999, 100)]

    def test_medians_count_only_dictations_near_each_length(self):
        groups = flow_history.medians(self.ROWS)
        self.assertEqual(groups["10"], {"median": 0.6, "dictations": 3})
        self.assertEqual(sum(entry["dictations"] for entry in groups.values()), 7)

    def test_average_gives_every_length_the_same_weight(self):
        result = flow_history.summarize(self.ROWS, self.ROWS + [(100, 10), (100, 10), (100, 10)])
        self.assertAlmostEqual(result["average"], (0.4 + 0.6 + 0.7 + 0.65 + 0.8) / 5)
        self.assertEqual(result["dictations"], 7)
        self.assertAlmostEqual(result["whole_history_ten_seconds"], 0.3)

    def test_only_totals_come_out(self):
        result = flow_history.summarize(self.ROWS, self.ROWS)
        self.assertEqual(set(result), {"groups", "dictations", "average", "whole_history_ten_seconds"})


if __name__ == "__main__":
    unittest.main()
