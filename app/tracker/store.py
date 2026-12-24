"""Where applications are kept: DynamoDB in the cluster, memory for local use."""

import uuid
from dataclasses import asdict, dataclass, field
from datetime import UTC, datetime
from typing import Protocol

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

STATUSES = ("saved", "applied", "interview", "offer", "rejected", "closed")


def _now() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


@dataclass
class Application:
    company: str
    role: str
    link: str = ""
    status: str = "saved"
    id: str = field(default_factory=lambda: uuid.uuid4().hex)
    updated: str = field(default_factory=_now)


class Store(Protocol):
    def check(self) -> None: ...
    def list(self) -> list[Application]: ...
    def add(self, application: Application) -> None: ...
    def set_status(self, application_id: str, status: str) -> bool: ...
    def delete(self, application_id: str) -> None: ...


class MemoryStore:
    """Loses its data on restart and is not shared between copies of the app."""

    def __init__(self) -> None:
        self._items: dict[str, Application] = {}

    def check(self) -> None:
        pass

    def list(self) -> list[Application]:
        return list(self._items.values())

    def add(self, application: Application) -> None:
        self._items[application.id] = application

    def set_status(self, application_id: str, status: str) -> bool:
        item = self._items.get(application_id)
        if item is None:
            return False
        item.status, item.updated = status, _now()
        return True

    def delete(self, application_id: str) -> None:
        self._items.pop(application_id, None)


class DynamoStore:
    def __init__(self, table_name: str, endpoint_url: str | None = None) -> None:
        config = Config(connect_timeout=2, read_timeout=5, retries={"mode": "standard", "max_attempts": 3})
        self._table = boto3.resource("dynamodb", endpoint_url=endpoint_url, config=config).Table(table_name)

    def check(self) -> None:
        self._table.load()

    def list(self) -> list[Application]:
        # A scan is fine here: one person's list is a few hundred small items.
        page = self._table.scan()
        items = page["Items"]
        while "LastEvaluatedKey" in page:
            page = self._table.scan(ExclusiveStartKey=page["LastEvaluatedKey"])
            items += page["Items"]
        return [Application(**item) for item in items]

    def add(self, application: Application) -> None:
        self._table.put_item(Item=asdict(application))

    def set_status(self, application_id: str, status: str) -> bool:
        try:
            self._table.update_item(
                Key={"id": application_id},
                UpdateExpression="SET #s = :s, updated = :u",
                ConditionExpression="attribute_exists(id)",
                ExpressionAttributeNames={"#s": "status"},
                ExpressionAttributeValues={":s": status, ":u": _now()},
            )
        except ClientError as error:
            if error.response["Error"]["Code"] == "ConditionalCheckFailedException":
                return False
            raise
        return True

    def delete(self, application_id: str) -> None:
        self._table.delete_item(Key={"id": application_id})
