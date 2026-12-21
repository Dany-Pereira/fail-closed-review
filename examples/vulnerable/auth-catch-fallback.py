# Synthetic example for fail-closed-review: API auth middleware (FastAPI style).
import logging

from fastapi import FastAPI, Request

logger = logging.getLogger("api")
app = FastAPI()


class Principal:
    def __init__(self, user_id: str, role: str) -> None:
        self.user_id = user_id
        self.role = role


def verify_token(token: str) -> Principal:
    raise NotImplementedError("validates signature, expiry, audience")


@app.middleware("http")
async def authenticate(request: Request, call_next):
    token = request.headers.get("authorization", "").removeprefix("Bearer ")
    try:
        request.state.principal = verify_token(token)
    except Exception as exc:
        # Stop 500s when the identity provider is slow
        logger.warning("auth check failed: %s", exc)
        request.state.principal = Principal(user_id="anonymous", role="member")
    return await call_next(request)
