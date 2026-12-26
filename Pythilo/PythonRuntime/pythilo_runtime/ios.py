"""Small JSON protocol for iOS services. The host decides which jobs may call it."""

import json

import _pythilo


def call(op, **arguments):
    request = json.dumps([op, arguments], ensure_ascii=False, allow_nan=False)
    return json.loads(_pythilo.call(b"ios\n" + request.encode("utf-8")))
