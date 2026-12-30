# Databricks notebook source
"""Load the public, provisional disease-count CSV into Delta tables."""

# COMMAND ----------

from pyspark.sql import Window, functions as F


REQUIRED = (
    "DISEASE_NAME YEAR DATE_START DATE_END DATE_TYPE RPT_AS_OF_DATE LOCATION "
    "LOCATION_LEVEL METRIC_NAME METRIC_VALUE DATA_ANNOTATION STRAT_ID STRAT_VALUE"
).split()
GRAIN = [
    "disease", "report_year", "period_start", "period_end", "date_type",
    "as_of_date", "metric", "strat_id", "strat_value",
]


def bronze(spark, source):
    raw = (
        spark.read.option("header", True)
        .option("mode", "FAILFAST")
        .option("enforceSchema", False)
        .csv(source)
    )
    if raw.columns != REQUIRED:
        raise ValueError("Public CSV header does not match the reference contract")
    return raw.select(*REQUIRED)


def silver(raw):
    """Return accepted and quarantined rows, keeping nulls and annotations independent."""
    cleaned = raw.select(*(F.trim(F.col(name)).alias(f"raw_{name}") for name in REQUIRED))
    typed = cleaned.select(
        "*",
        F.col("raw_DISEASE_NAME").alias("disease"),
        F.expr("try_cast(raw_YEAR as smallint)").alias("report_year"),
        F.expr("cast(try_to_timestamp(raw_DATE_START, 'MM/dd/yyyy') as date)").alias("period_start"),
        F.expr("cast(try_to_timestamp(raw_DATE_END, 'MM/dd/yyyy') as date)").alias("period_end"),
        F.col("raw_DATE_TYPE").alias("date_type"),
        F.expr("cast(try_to_timestamp(raw_RPT_AS_OF_DATE, 'MM/dd/yyyy') as date)").alias("as_of_date"),
        F.col("raw_LOCATION").alias("location"),
        F.col("raw_LOCATION_LEVEL").alias("location_level"),
        F.col("raw_METRIC_NAME").alias("metric"),
        F.expr("try_cast(nullif(raw_METRIC_VALUE, '') as int)").alias("metric_value"),
        F.expr("try_cast(nullif(raw_DATA_ANNOTATION, '') as tinyint)").alias("annotation"),
        F.coalesce("raw_STRAT_ID", F.lit("")).alias("strat_id"),
        F.coalesce("raw_STRAT_VALUE", F.lit("")).alias("strat_value"),
    )
    has_metric = F.length(F.coalesce("raw_METRIC_VALUE", F.lit(""))) > 0
    has_annotation = F.length(F.coalesce("raw_DATA_ANNOTATION", F.lit(""))) > 0
    bad_dates = (
        F.col("period_start").isNull() | F.col("period_end").isNull()
        | F.col("as_of_date").isNull() | (F.col("period_end") < F.col("period_start"))
        | (F.col("as_of_date") < F.col("period_end"))
    )
    classified = typed.withColumn(
        "quarantine_reason",
        F.when(~F.coalesce(F.length("disease").between(1, 100), F.lit(False)), "Invalid disease")
        .when(
            ~F.coalesce(F.col("report_year").between(1900, 2199), F.lit(False))
            | (F.col("report_year") != F.year("period_start")),
            "Invalid report year",
        )
        .when(bad_dates, "Invalid reporting dates")
        .when(~F.coalesce(F.col("date_type").isin("MONTH", "YTD"), F.lit(False)), "Invalid date type")
        .when(
            ~F.coalesce(F.length("location").between(1, 100), F.lit(False))
            | ~F.coalesce(F.col("location_level").isin("STATE", "LHJ"), F.lit(False))
            | ((F.col("location_level") == "STATE") & (F.col("location") != "CALIFORNIA")),
            "Invalid location",
        )
        .when(~F.coalesce(F.col("metric") == "N_CASES_PROVISIONAL", F.lit(False)), "Invalid metric")
        .when(has_metric & (F.col("metric_value").isNull() | (F.col("metric_value") < 0)), "Invalid metric value")
        .when(has_annotation & ~F.coalesce(F.col("annotation").isin(1, 2), F.lit(False)), "Invalid annotation")
        .when((F.length("strat_id") > 40) | (F.length("strat_value") > 40), "Invalid stratification"),
    )
    key = Window.partitionBy(*GRAIN, "location", "location_level")
    checks = classified.withColumn(
        "valid_key_rows", F.count(F.when(F.col("quarantine_reason").isNull(), 1)).over(key)
    ).withColumn(
        "quarantine_reason",
        F.when(
            F.col("quarantine_reason").isNull() & (F.col("valid_key_rows") > 1), "Duplicate reference key"
        ).otherwise(F.col("quarantine_reason")),
    )
    valid = checks.where(F.col("quarantine_reason").isNull()).select(
        *GRAIN, "location", "location_level", "metric_value", "annotation"
    )
    invalid = checks.where(F.col("quarantine_reason").isNotNull()).select(
        *(F.col(f"raw_{name}").alias(name) for name in REQUIRED), "quarantine_reason"
    )
    return valid, invalid


def gold(valid):
    """Compare each state total with the available LHJ values and expose missing counts."""
    local = F.col("location_level") == "LHJ"
    return (
        valid.groupBy(*GRAIN)
        .agg(
            F.max(F.when(F.col("location_level") == "STATE", F.col("metric_value"))).alias("state_count"),
            F.sum(F.when(local, F.col("metric_value"))).alias("known_jurisdiction_sum"),
            F.count(F.when(local & F.col("metric_value").isNull(), 1)).alias("missing_jurisdiction_values"),
            F.count(F.when(local & F.col("metric_value").isNotNull(), 1)).alias("known_jurisdiction_values"),
        )
        .withColumn("difference", F.col("state_count") - F.col("known_jurisdiction_sum"))
    )


def run(spark, source, schema):
    incoming = bronze(spark, source)
    incoming.write.format("delta").mode("overwrite").saveAsTable(f"{schema}.disease_counts_bronze")
    accepted, quarantine = silver(incoming)
    quarantine.write.format("delta").mode("overwrite").saveAsTable(f"{schema}.disease_counts_quarantine")
    if not accepted.take(1):
        raise ValueError("Reference file has no valid rows")
    accepted.write.format("delta").mode("overwrite").saveAsTable(f"{schema}.disease_counts_silver")
    gold(accepted).write.format("delta").mode("overwrite").saveAsTable(f"{schema}.disease_counts_gold")


# COMMAND ----------

if "dbutils" in globals():
    dbutils.widgets.text("source", "")
    dbutils.widgets.text("schema", "default")
    run(spark, dbutils.widgets.get("source"), dbutils.widgets.get("schema"))
