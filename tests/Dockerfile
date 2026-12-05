FROM python:3.12-slim
RUN apt-get update && apt-get upgrade -y && rm -rf /var/lib/apt/lists/*
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt && pip uninstall -y pip
COPY stress_test.py pentest.py /app/
USER nobody
ENTRYPOINT ["python"]
