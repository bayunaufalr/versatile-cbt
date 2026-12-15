import unittest

from scoring import grade_exam, estimate_rasch_ability


class ScoringTests(unittest.TestCase):
    def test_single_choice_full_or_zero(self):
        questions = [{"id": "q0001", "questionType": "single_choice", "points": 2}]
        keys = {"q0001": {"correctOption": "B"}}
        result = grade_exam(questions, keys, {"q0001": "B"})
        self.assertEqual(result["score"], 2.0)
        result = grade_exam(questions, keys, {"q0001": "A"})
        self.assertEqual(result["score"], 0.0)

    def test_multiple_choice_partial_points(self):
        questions = [{"id": "q0001", "questionType": "multiple_choice", "gradingMode": "partial", "points": 4}]
        keys = {"q0001": {"correctOptions": ["A", "C"]}}
        result = grade_exam(questions, keys, {"q0001": ["A"]})
        self.assertEqual(result["score"], 2.0)

    def test_multiple_choice_all_or_nothing(self):
        questions = [{"id": "q0001", "questionType": "multiple_choice", "gradingMode": "all_or_nothing", "points": 4}]
        keys = {"q0001": {"correctOptions": ["A", "C"]}}
        result = grade_exam(questions, keys, {"q0001": ["A"]})
        self.assertEqual(result["score"], 0.0)

    def test_true_false_partial_points(self):
        questions = [{"id": "q0001", "questionType": "true_false", "gradingMode": "partial", "points": 2}]
        keys = {"q0001": {"correctAnswers": {"s1": True, "s2": False}}}
        result = grade_exam(questions, keys, {"q0001": {"s1": True, "s2": True}})
        self.assertEqual(result["score"], 1.0)

    def test_matching_all_or_nothing(self):
        questions = [{"id": "q0001", "questionType": "matching", "gradingMode": "all_or_nothing", "points": 3}]
        keys = {"q0001": {"correctPairs": {"l1": "r1", "l2": "r2"}}}
        result = grade_exam(questions, keys, {"q0001": {"l1": "r1", "l2": "r1"}})
        self.assertEqual(result["score"], 0.0)

    def test_manual_is_pending_until_teacher_scores(self):
        questions = [{"id": "q0001", "questionType": "essay", "points": 5}]
        pending = grade_exam(questions, {}, {"q0001": "Jawaban"}, {})
        self.assertTrue(pending["manualPending"])
        graded = grade_exam(questions, {}, {"q0001": "Jawaban"}, {"q0001": {"score": 4}})
        self.assertFalse(graded["manualPending"])
        self.assertEqual(graded["score"], 4.0)

    def test_irt_rasch_returns_0_to_100_scale(self):
        questions = [
            {"id": "q0001", "questionType": "single_choice", "points": 1, "difficulty": -1},
            {"id": "q0002", "questionType": "single_choice", "points": 1, "difficulty": 1},
        ]
        keys = {
            "q0001": {"correctOption": "A", "difficulty": -1},
            "q0002": {"correctOption": "A", "difficulty": 1},
        }
        result = grade_exam(questions, keys, {"q0001": "A", "q0002": "B"}, use_irt=True)
        self.assertEqual(result["scoreSystem"], "rasch_1pl")
        self.assertEqual(result["maxScore"], 100.0)
        self.assertGreaterEqual(result["score"], 0)
        self.assertLessEqual(result["score"], 100)

    def test_rasch_extreme_response_is_bounded(self):
        self.assertEqual(estimate_rasch_ability([(0, 0), (0, 1)]), -6.0)
        self.assertEqual(estimate_rasch_ability([(1, 0), (1, 1)]), 6.0)

    def test_irt_rejects_uncalibrated_items(self):
        questions = [
            {"id": "q0001", "questionType": "single_choice", "points": 1}
        ]
        keys = {"q0001": {"correctOption": "A"}}
        with self.assertRaisesRegex(ValueError, "difficulty"):
            grade_exam(questions, keys, {"q0001": "A"}, use_irt=True)



if __name__ == "__main__":
    unittest.main()
