"""Data sources used by the pipeline.

All sources are free, official and need no API key.
"""

EUROSTAT_API = "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data"
ECB_API = "https://data-api.ecb.europa.eu/service/data"

# Eurostat datasets: (dataset code, query filters). Filters are passed as
# query parameters, so the order of dimensions does not matter.
EUROSTAT_DATASETS = {
    # House price index, quarterly, 2015 = 100, all dwellings
    "prc_hpi_q": {
        "freq": "Q",
        "unit": "I15_Q",
        "purchase": "TOTAL",
        "sinceTimePeriod": "2005-Q1",
    },
    # HICP (consumer prices), monthly. ECOICOP ver. 2 since Feb 2026.
    #   TOTAL = all items, CP041 = actual rentals for housing
    "prc_hicp_minr": {
        "freq": "M",
        "unit": "I15",
        "coicop18": ["TOTAL", "CP041"],
        "sinceTimePeriod": "2005-01",
    },
}

# ECB series keys (SDMX). An empty position in a key is a wildcard.
ECB_SERIES = {
    # Deposit facility rate and main refinancing operations rate (business daily)
    "ecb_policy_rates": ("FM", "B.U2.EUR.4F.KR.DFR+MRR_FR.LEV"),
    # Interest rate on new loans to households for house purchase, by country
    "ecb_mortgage_rates": ("MIR", "M..B.A2C.AM.R.A.2250.EUR.N"),
}

START_PERIOD = "2005-01-01"
