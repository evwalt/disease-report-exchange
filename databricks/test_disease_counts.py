from pathlib import Path
import unittest

from pyspark.sql import SparkSession

from disease_counts import REQUIRED, bronze, gold, silver


class ReferenceTransforms(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.spark = (
            SparkSession.builder.master("local[2]").appName("exchange-test")
            .config("spark.ui.enabled", "false")
            .config("spark.sql.shuffle.partitions", "2")
            .getOrCreate()
        )

    @classmethod
    def tearDownClass(cls):
        cls.spark.stop()

    def test_public_snapshot(self):
        path = Path(__file__).resolve().parents[1] / "data/reference/idbcounts.csv"
        incoming = bronze(self.spark, str(path))
        valid, quarantine = silver(incoming)
        self.assertFalse(quarantine.take(1))
        self.assertTrue(valid.where("annotation = 1 and metric_value is null").take(1))
        self.assertTrue(valid.where("annotation = 2 and metric_value is null").take(1))
        self.assertTrue(valid.where("metric_value = 0").take(1))

    def test_comparison_and_quarantine(self):
        def row(location, level, value, annotation):
            return (
                "DEMO", "2026", "01/01/2026", "01/31/2026", "MONTH", "02/15/2026",
                location, level, "N_CASES_PROVISIONAL", value, annotation, "MONTH", "JANUARY",
            )

        raw = self.spark.createDataFrame(
            [row("CALIFORNIA", "STATE", "5", ""), row("Yolo", "LHJ", "2", ""),
             row("Alameda", "LHJ", "", "2"), row("San Diego", "LHJ", "bad", "1")],
            REQUIRED,
        )
        valid, rejected = silver(raw)
        self.assertEqual(rejected.first().quarantine_reason, "Invalid metric value")
        result = gold(valid).first()
        self.assertEqual(result.difference, 3)
        self.assertEqual(result.missing_jurisdiction_values, 1)
