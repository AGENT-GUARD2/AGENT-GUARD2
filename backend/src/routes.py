from services import identity


def route(event: dict) -> tuple[int, dict]:
    match event.get("httpMethod"), event.get("path"):
        case "GET", "/api/v1/healthz":
            return 200, {"status": "ok"}
        case "GET", "/api/v1/me":
            return 200, identity(event)
        case _:
            return 404, {"error": "Not found"}
