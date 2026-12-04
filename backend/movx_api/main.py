import logging
import time

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import text

from . import __version__
from .config import get_settings
from .db import session
from .routers import admin, attempts, auth, deliveries, squad, users

log = logging.getLogger("movx_api")


def _version(v: str) -> tuple[int, ...]:
    """'1.16.0+16' -> (1, 16, 0); '' or junk -> ()."""
    try:
        return tuple(int(p) for p in v.split("+")[0].strip().split(".") if p != "")
    except ValueError:
        return ()


def create_app() -> FastAPI:
    s = get_settings()
    app = FastAPI(
        title="movx API",
        version=__version__,
        docs_url=None if s.is_production else "/docs",
        redoc_url=None,
        openapi_url=None if s.is_production else "/openapi.json",
    )
    if s.cors_origins:
        app.add_middleware(CORSMiddleware, allow_origins=s.cors_origins, allow_methods=["*"],
                           allow_headers=["Authorization", "Content-Type", "If-Match", "X-Movx-App"],
                           expose_headers=["ETag"])

    @app.middleware("http")
    async def app_version_gate(request: Request, call_next):
        need = _version(s.min_app_version)
        if need and request.url.path.startswith("/api/") and request.method != "OPTIONS":
            have = _version(request.headers.get("x-movx-app", ""))
            if have < need:
                return JSONResponse(
                    {"detail": {"code": "update_required", "minVersion": s.min_app_version,
                                "message": f"Update movx to {s.min_app_version} or later to sync with this team server."}},
                    status_code=426, headers={"Upgrade": "movx/" + s.min_app_version})
        return await call_next(request)

    @app.middleware("http")
    async def headers_and_log(request: Request, call_next):
        t = time.perf_counter()
        try:
            response = await call_next(request)
        except Exception:
            log.exception("unhandled error on %s %s", request.method, request.url.path)
            response = JSONResponse({"detail": "Something went wrong on the server."}, status_code=500)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["X-Frame-Options"] = "DENY"
        response.headers["Referrer-Policy"] = "no-referrer"
        log.info("%s %s %s %.0fms", request.method, request.url.path, response.status_code, (time.perf_counter() - t) * 1000)
        return response

    for r in (auth.router, users.router, squad.router, deliveries.router, attempts.router, admin.router):
        app.include_router(r, prefix="/api/v1")

    @app.get("/healthz", include_in_schema=False)
    def health():
        try:
            with session() as db:
                db.execute(text("select 1"))
        except Exception:
            return JSONResponse({"status": "db-down"}, status_code=503)
        return {"status": "ok", "version": __version__}

    return app


logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
app = create_app()
