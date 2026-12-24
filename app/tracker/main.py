"""Job application tracker.

Set TABLE_NAME to use DynamoDB. Without it the app keeps its data in memory,
which is handy for trying it out.
"""

import logging
import os
import time
from pathlib import Path
from typing import Annotated
from urllib.parse import urlsplit

from fastapi import FastAPI, Form, HTTPException, Request
from fastapi.responses import HTMLResponse, PlainTextResponse, RedirectResponse, Response
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

from tracker.store import STATUSES, Application, DynamoStore, MemoryStore, Store

HERE = Path(__file__).parent
log = logging.getLogger("tracker")
templates = Jinja2Templates(directory=HERE / "templates")

REQUESTS = Counter("tracker_http_requests_total", "HTTP requests.", ["method", "route", "status"])
DURATION = Histogram("tracker_http_request_duration_seconds", "HTTP request duration.", ["route"])

Text = Annotated[str, Form(min_length=1, max_length=120)]


def store_from_environment() -> Store:
    table = os.environ.get("TABLE_NAME")
    if table:
        return DynamoStore(table, os.environ.get("DYNAMODB_ENDPOINT") or None)
    return MemoryStore()


def create_app(store: Store | None = None) -> FastAPI:
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
    app.state.store = store or store_from_environment()
    app.state.checked = False
    app.mount("/static", StaticFiles(directory=HERE / "static"), name="static")

    @app.middleware("http")
    async def guard_and_measure(request: Request, call_next):
        start = time.perf_counter()
        # Browsers label cross-site requests, so another site cannot submit our forms.
        if request.method == "POST" and request.headers.get("sec-fetch-site", "none") not in ("same-origin", "none"):
            response: Response = PlainTextResponse("Cross-site request refused", status_code=403)
        else:
            try:
                response = await call_next(request)
            except Exception:
                log.exception("Request failed")
                response = PlainTextResponse("Something went wrong", status_code=500)
        route = getattr(request.scope.get("route"), "path", "other")
        REQUESTS.labels(request.method, route, response.status_code).inc()
        DURATION.labels(route).observe(time.perf_counter() - start)
        response.headers["Content-Security-Policy"] = (
            "default-src 'none'; style-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
        )
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        return response

    @app.get("/", response_class=HTMLResponse)
    def board(request: Request):
        items = sorted(app.state.store.list(), key=lambda item: item.updated, reverse=True)
        columns = {status: [item for item in items if item.status == status] for status in STATUSES}
        return templates.TemplateResponse(request, "board.html", {"columns": columns, "total": len(items)})

    @app.post("/applications")
    def add(company: Text, role: Text, link: Annotated[str, Form(max_length=500)] = ""):
        company, role, link = company.strip(), role.strip(), link.strip()
        if not company or not role:
            raise HTTPException(422, "Company and role are required")
        if link and (urlsplit(link).scheme not in ("http", "https") or not urlsplit(link).netloc):
            raise HTTPException(422, "The link must start with http:// or https://")
        app.state.store.add(Application(company=company, role=role, link=link))
        return RedirectResponse("/", status_code=303)

    @app.post("/applications/{application_id}/status")
    def set_status(application_id: str, status: Annotated[str, Form()]):
        if status not in STATUSES:
            raise HTTPException(422, "Unknown status")
        if not app.state.store.set_status(application_id, status):
            raise HTTPException(404, "Application not found")
        return RedirectResponse("/", status_code=303)

    @app.post("/applications/{application_id}/delete")
    def delete(application_id: str):
        app.state.store.delete(application_id)
        return RedirectResponse("/", status_code=303)

    @app.get("/healthz", response_class=PlainTextResponse)
    def healthz():
        return "ok"

    @app.get("/readyz", response_class=PlainTextResponse)
    def readyz():
        # Checked until it first succeeds. A later database problem must not take
        # every copy out of service at once; the error-rate alert covers that.
        if not app.state.checked:
            try:
                app.state.store.check()
            except Exception as error:
                log.warning("Store is not reachable: %s", error)
                raise HTTPException(503, "Store is not reachable") from error
            app.state.checked = True
        return "ready"

    @app.get("/metrics")
    def metrics():
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

    return app
