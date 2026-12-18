.PHONY: db install pipeline offline dashboard test

db:            ## start PostgreSQL in Docker
	docker compose up -d db

install:       ## install Python dependencies
	pip install -r requirements.txt

pipeline:      ## download fresh data from Eurostat + ECB and rebuild everything
	python -m pipeline.run

offline:       ## rebuild from the files already in data/raw (no download)
	python -m pipeline.run --skip-extract

dashboard:     ## open the Streamlit dashboard
	streamlit run dashboard/app.py

test:          ## run unit + SQL tests (needs a running database)
	pytest -q
