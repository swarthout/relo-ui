class ServiceError(Exception):
    def __init__(self, message, code="invalidArguments", status=400):
        self.message, self.code, self.status = (message, code, status)


def require(payload, fields):
    if set(payload) != set(fields):
        raise ServiceError("Unexpected or missing fields")
    for key, expected in fields.items():
        if not isinstance(payload[key], expected) or (
            isinstance(payload[key], bool) and expected is not bool
        ):
            raise ServiceError(f"Invalid {key}")
