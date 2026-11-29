class UnauthorizedError(Exception):
    pass


def identity(event: dict) -> dict:
    claims = event.get("requestContext", {}).get("authorizer", {}).get("claims", {})
    if not isinstance(claims, dict) or not claims.get("sub"):
        raise UnauthorizedError
    return {"id": claims["sub"], "email": claims.get("email", "")}
