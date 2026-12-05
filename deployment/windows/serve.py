"""Serve the bundled SPA and API from a single loopback origin."""
from pathlib import Path

from fastapi.staticfiles import StaticFiles
from starlette.exceptions import HTTPException

from app.main import app


class Frontend(StaticFiles):
    async def get_response(self, path, scope):
        try:
            return await super().get_response(path, scope)
        except HTTPException as error:
            if error.status_code != 404 or not path or Path(path).suffix or path.split("/")[0] in {"api", "uploads", "assets"}:
                raise
            return await super().get_response("index.html", scope)


class LocalApplication:
    def __init__(self):
        self.frontend = Frontend(directory=Path(__file__).resolve().parent.parent / "web", html=True)

    async def __call__(self, scope, receive, send):
        if scope["type"] == "http" and scope["path"] == "/":
            await self.frontend(scope, receive, send)
        else:
            await app(scope, receive, send)


app.mount("/", Frontend(directory=Path(__file__).resolve().parent.parent / "web", html=True))
application = LocalApplication()
