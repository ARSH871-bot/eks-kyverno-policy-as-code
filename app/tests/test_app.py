import boto3
import pytest
from fastapi.testclient import TestClient
from moto import mock_aws

from tracker.main import create_app
from tracker.store import DynamoStore, MemoryStore


@pytest.fixture(params=["memory", "dynamodb"])
def store(request, monkeypatch):
    if request.param == "memory":
        yield MemoryStore()
        return
    for name, value in {
        "AWS_ACCESS_KEY_ID": "test",
        "AWS_SECRET_ACCESS_KEY": "test",
        "AWS_DEFAULT_REGION": "us-east-1",
    }.items():
        monkeypatch.setenv(name, value)
    monkeypatch.delenv("AWS_PROFILE", raising=False)
    with mock_aws():
        boto3.client("dynamodb").create_table(
            TableName="jobs",
            BillingMode="PAY_PER_REQUEST",
            KeySchema=[{"AttributeName": "id", "KeyType": "HASH"}],
            AttributeDefinitions=[{"AttributeName": "id", "AttributeType": "S"}],
        )
        yield DynamoStore("jobs")


@pytest.fixture
def client(store):
    return TestClient(create_app(store), raise_server_exceptions=False)


def add(client, **fields):
    data = {"company": "Acme", "role": "Platform engineer", "link": "https://example.com/job"} | fields
    return client.post("/applications", data=data)


def test_add_move_and_delete(client, store):
    page = add(client)
    assert page.status_code == 200
    assert "Platform engineer" in page.text and "Acme" in page.text
    item = store.list()[0]
    assert item.status == "saved"

    assert client.post(f"/applications/{item.id}/status", data={"status": "interview"}).status_code == 200
    assert store.list()[0].status == "interview"

    assert client.post(f"/applications/{item.id}/delete").status_code == 200
    assert store.list() == []


@pytest.mark.parametrize(
    "fields",
    [{"company": ""}, {"role": "   "}, {"link": "javascript:alert(1)"}, {"link": "https://"}, {"role": "x" * 121}],
)
def test_invalid_input_is_refused(client, store, fields):
    assert add(client, **fields).status_code == 422
    assert store.list() == []


def test_unknown_status_and_id(client, store):
    add(client)
    item = store.list()[0]
    assert client.post(f"/applications/{item.id}/status", data={"status": "hired"}).status_code == 422
    assert client.post("/applications/missing/status", data={"status": "offer"}).status_code == 404
    assert len(store.list()) == 1


def test_input_is_escaped(client):
    page = add(client, company="<script>alert(1)</script>")
    assert "<script>" not in page.text and "&lt;script&gt;" in page.text


def test_cross_site_posts_are_refused(client, store):
    refused = client.post("/applications", data={"company": "a", "role": "b"}, headers={"sec-fetch-site": "cross-site"})
    assert refused.status_code == 403
    assert store.list() == []


def test_health_and_metrics(client):
    assert client.get("/healthz").text == "ok"
    assert client.get("/readyz").text == "ready"
    client.get("/")
    assert 'tracker_http_requests_total{method="GET",route="/",status="200"}' in client.get("/metrics").text


class BrokenStore(MemoryStore):
    def check(self):
        raise ConnectionError("no database")

    def list(self):
        raise ConnectionError("no database")


def test_unreachable_database():
    client = TestClient(create_app(BrokenStore()), raise_server_exceptions=False)
    assert client.get("/healthz").status_code == 200
    assert client.get("/readyz").status_code == 503
    failed = client.get("/")
    assert failed.status_code == 500 and "no database" not in failed.text
    assert 'route="/",status="500"' in client.get("/metrics").text


def test_rejected_applications_have_their_own_column(client, store):
    add(client)
    item = store.list()[0]
    client.post(f"/applications/{item.id}/status", data={"status": "rejected"})
    assert "<h2>Rejected <span>1</span></h2>" in client.get("/").text
