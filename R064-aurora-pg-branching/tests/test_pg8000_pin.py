# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
"""Run lambda/handler.py against the REAL pg8000 that setup.sh pins (boto3 is faked; no AWS, no database).

Run it with the pinned version installed, for example:
    uv run --no-project --python 3.12 --with "pg8000==$PIN" python tests/test_pg8000_pin.py

What it pins down: the installed pg8000 is the version setup.sh bundles; the handler's connect arguments
(user, password, host, port, database, ssl_context, timeout) are accepted by that version; and TLS stays
mandatory: a server that refuses TLS, or breaks the handshake, gets an error and never a login message.
The socket is a local socketpair, so nothing leaves the machine.
"""

from __future__ import annotations

import json
import os
import re
import socket
import ssl
import struct
import sys
import threading
import types
from importlib.metadata import version
from pathlib import Path
from typing import Final

HERE: Final = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "lambda"))

PIN_RX: Final = re.compile(r"pg8000==([0-9][0-9.]*)")
SSL_REQUEST: Final = struct.pack("!ii", 8, 80877103)
PARENT: Final = "r064-brn-parent.cluster-abc123.us-east-2.rds.amazonaws.com"
FAKE_VALUE: Final = "fake-value-for-test"
ARN_FROM_CONFIG: Final = "arn-from-config"


def pinned_version() -> str:
    """Return the pg8000 version setup.sh installs into the Lambda bundle."""
    found = PIN_RX.findall((HERE.parent / "setup.sh").read_text())
    assert len(found) == 1, f"expected one pg8000 pin in setup.sh, found {found}"
    return str(found[0])


class FakeSecrets:
    def get_secret_value(self, SecretId: str) -> dict[str, str]:
        return {
            "SecretString": json.dumps(
                {"username": "demoadmin", "password": FAKE_VALUE}
            )
        }


def install_fake_boto3() -> None:
    boto3 = types.ModuleType("boto3")
    boto3.__dict__.update(client=lambda *_a, **_k: FakeSecrets())
    botocore = types.ModuleType("botocore")
    botocore_config = types.ModuleType("botocore.config")
    botocore_config.__dict__.update(Config=lambda **_k: None)
    sys.modules.update(
        {"boto3": boto3, "botocore": botocore, "botocore.config": botocore_config}
    )


def serve_once(server: socket.socket, reply: bytes, received: list[bytes]) -> None:
    """Read pg8000's SSLRequest, answer with `reply`, record anything sent after it, then close."""
    with server:
        received.append(server.recv(8))
        server.sendall(reply)
        server.settimeout(2)
        try:
            received.append(server.recv(4096))
        except (TimeoutError, OSError):
            received.append(b"")


def run_against(
    reply: bytes,
) -> tuple[BaseException, list[bytes], list[tuple[object, ...]]]:
    """Call the handler with pg8000's socket replaced by one end of a socketpair."""
    import handler
    import pg8000.core
    import pg8000.exceptions

    client, server = socket.socketpair()
    received: list[bytes] = []
    dialled: list[tuple[object, ...]] = []

    def fake_create_connection(
        address: tuple[str, int],
        timeout: float | None = None,
        source_address: object = None,
    ) -> socket.socket:
        dialled.append((address, timeout))
        return client

    thread = threading.Thread(target=serve_once, args=(server, reply, received))
    thread.start()
    original = pg8000.core.socket.create_connection
    pg8000.core.socket.create_connection = fake_create_connection
    try:
        handler.handler({"target": "parent", "statements": ["select 1"]}, None)
    except (
        pg8000.exceptions.InterfaceError,
        OSError,
    ) as e:  # ssl.SSLError is an OSError
        error: BaseException = e
    else:
        raise AssertionError("the handler connected to a server that never spoke TLS")
    finally:
        pg8000.core.socket.create_connection = original
        client.close()
        thread.join(5)
    return error, received, dialled


def main() -> None:
    pin = pinned_version()
    assert version("pg8000") == pin, (
        f"installed pg8000 {version('pg8000')} is not the setup.sh pin {pin}"
    )

    install_fake_boto3()
    import pg8000.exceptions

    os.environ.update(
        DB_NAME="demo",
        SECRET_ARN=ARN_FROM_CONFIG,
        DB_HOSTS=json.dumps({"parent": PARENT}),
    )
    # The real RDS CA bundle is downloaded by setup.sh; offline, a default context has the same checks on.
    real_create = ssl.create_default_context
    ssl.__dict__.update(create_default_context=lambda **_k: real_create())

    # 1. The server refuses TLS: pg8000 must raise, and must not fall back to a plaintext login.
    error, received, dialled = run_against(b"N")
    assert dialled == [((PARENT, 5432), 120)], dialled
    assert received[0] == SSL_REQUEST, received
    assert isinstance(error, pg8000.exceptions.InterfaceError) and "refuses SSL" in str(
        error
    ), repr(error)
    assert received[1] == b"", (
        "pg8000 sent a startup message after the server refused TLS"
    )

    # 2. The server agrees to TLS, then breaks the handshake: the verifying context must fail it.
    error, received, _ = run_against(b"S")
    assert received[0] == SSL_REQUEST, received
    assert isinstance(error, (ssl.SSLError, OSError)), repr(error)
    assert not received[1].startswith(b"\x00\x03\x00\x00"), (
        "a plaintext startup message was sent"
    )

    print(f"pg8000 {pin} tests ok")


if __name__ == "__main__":
    main()
