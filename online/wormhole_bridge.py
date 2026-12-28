"""Bridge qDraw's loopback board stream into Magic Wormhole Dilation."""
import argparse
import os
import re
import sys
import threading

try:
    import certifi

    if sys.platform == "win32" and not os.getenv("SSL_CERT_FILE"):
        os.environ["SSL_CERT_FILE"] = certifi.where()

    from twisted.internet import defer, endpoints, protocol, task
    from twisted.python.failure import Failure
    from wormhole import ConnectedPeer, ReconnectingPeer, create
    from wormhole.cli.public_relay import MAILBOX_RELAY, TRANSIT_RELAY
    from wormhole.errors import WrongPasswordError
except ImportError as error:
    print(error, file=sys.stderr)
    print("ERROR Install the qDraw online helper dependencies.", flush=True)
    raise SystemExit(1)


APP_ID = "com.qdraw.multiplayer/board-v1"
STREAM = "qdraw-board"
LOOPBACK = "127.0.0.1"
CONNECT_TIMEOUT = 30
MAX_GUESTS = 8


def report(event, value):
    print(event, str(value).replace("\r", " ").replace("\n", " "), flush=True)


class BoardPipe(protocol.Protocol):
    def __init__(self, *, local=False, on_connect=None):
        self.local = local
        self.on_connect = on_connect
        self.peer = None
        self.pending = bytearray()
        self.closed = defer.Deferred()

    def connectionMade(self):
        if self.local:
            self.transport.pauseProducing()
        if self.on_connect is not None:
            self.on_connect(self)

    def pair(self, remote):
        if self.closed.called or remote.closed.called:
            if not self.closed.called:
                self.transport.loseConnection()
            if not remote.closed.called:
                remote.transport.loseConnection()
            return
        self.peer, remote.peer = remote, self
        self.transport.resumeProducing()
        remote.transport.registerProducer(self, True)
        if remote.pending:
            self.transport.write(bytes(remote.pending))
            remote.pending.clear()

    def dataReceived(self, data):
        if self.peer is not None:
            self.peer.transport.write(data)
        elif len(self.pending) + len(data) <= 1024 * 1024:
            self.pending.extend(data)
        else:
            self.transport.loseConnection()

    def close_peer(self):
        peer = self.peer
        if peer is not None:
            self.peer = peer.peer = None
            # Dilation unregisters its producer when the subchannel closes.
            peer.transport.loseConnection()

    def connectionLost(self, reason):
        self.close_peer()
        if not self.closed.called:
            self.closed.callback(None)

    def pauseProducing(self):
        self.transport.pauseProducing()

    def resumeProducing(self):
        self.transport.resumeProducing()

    def stopProducing(self):
        self.transport.loseConnection()


class OneConnection(protocol.Factory):
    def __init__(self, *, local=False):
        self.local = local
        self.connection = defer.Deferred()

    def buildProtocol(self, address):
        if self.connection.called:
            return None
        return BoardPipe(local=self.local, on_connect=self.connection.callback)


def timed(reactor, operation):
    return operation.addTimeout(CONNECT_TIMEOUT, reactor)


async def close_wormhole(reactor, wormhole):
    try:
        await wormhole.close().addTimeout(2, reactor)
    except Exception:
        pass


def make_wormhole(reactor):
    return create(APP_ID, MAILBOX_RELAY, reactor, dilation=True)


class BoardStream:
    """Let Dilation recover brief outages, then release the editor's socket."""

    def __init__(self, reactor, wormhole):
        self.reactor = reactor
        self.local = None
        self.timeout = None
        self.channel = wormhole.dilate(
            TRANSIT_RELAY, expected_subprotocols=[STREAM],
            on_status_update=self.status_changed, ping_interval=10.0,
        )

    def status_changed(self, status):
        # A follower whose leader vanished can receive no reconnect notification.
        # Successful Dilation pings refresh the deadline on both ends.
        if isinstance(status.peer_connection, ConnectedPeer):
            self.cancel_timeout()
            self.timeout = self.reactor.callLater(60, self.disconnect)
        elif isinstance(status.peer_connection, ReconnectingPeer) and not self.timeout:
            self.timeout = self.reactor.callLater(CONNECT_TIMEOUT, self.disconnect)

    def cancel_timeout(self):
        if self.timeout:
            self.timeout.cancel()
            self.timeout = None

    def disconnect(self):
        self.timeout = None
        if self.local and not self.local.closed.called:
            self.local.transport.loseConnection()

    async def forward(self, local, remote):
        self.local = local
        local.pair(remote)
        try:
            await local.closed
        finally:
            self.cancel_timeout()
            local.close_peer()
            self.disconnect()


async def serve_guest(reactor, wormhole, port):
    listener = None
    try:
        stream = BoardStream(reactor, wormhole)
        dilated = stream.channel
        incoming = OneConnection()
        listener = await timed(reactor, dilated.listener_for(STREAM).listen(incoming))
        remote = await timed(reactor, incoming.connection)
        local = await endpoints.TCP4ClientEndpoint(reactor, LOOPBACK, port).connect(
            protocol.Factory.forProtocol(lambda: BoardPipe(local=True))
        )
        await stream.forward(local, remote)
    finally:
        if listener is not None:
            await defer.maybeDeferred(listener.stopListening)
        await close_wormhole(reactor, wormhole)


async def host(reactor, port):
    guests = set()
    try:
        await allocate_invites(reactor, port, guests)
    finally:
        active = list(guests)
        for guest in active:
            guest.cancel()
        await defer.DeferredList(active, consumeErrors=True)


async def allocate_invites(reactor, port, guests):
    first = True
    while True:
        if len(guests) >= MAX_GUESTS:
            report("FULL", "All guest slots are in use.")
            await defer.DeferredList(list(guests), fireOnOneCallback=True)

        wormhole = make_wormhole(reactor)
        try:
            wormhole.allocate_code(3)
            code = await timed(reactor, wormhole.get_code())
            report("READY" if first else "CODE", code)
            first = False
            await wormhole.get_verifier()
        except WrongPasswordError:
            report("NOTICE", "Incorrect invite attempt. Copy the new invite code.")
            await close_wormhole(reactor, wormhole)
            continue
        except defer.CancelledError:
            for guest in list(guests):
                guest.cancel()
            await close_wormhole(reactor, wormhole)
            raise
        except Exception:
            await close_wormhole(reactor, wormhole)
            raise
        report("USED", "Preparing the next invite...")
        guest = defer.ensureDeferred(serve_guest(reactor, wormhole, port))
        guests.add(guest)

        def finished(result, guest=guest):
            guests.discard(guest)
            if isinstance(result, Failure) and not result.check(defer.CancelledError):
                report("NOTICE", "Guest connection failed. Send the next code to retry.")
            return None

        guest.addBoth(finished)


async def join(reactor, code):
    wormhole = make_wormhole(reactor)
    listener = None
    try:
        wormhole.set_code(code)
        await timed(reactor, wormhole.get_verifier())
        stream = BoardStream(reactor, wormhole)
        dilated = stream.channel
        await timed(reactor, dilated.when_dilated())
        incoming = OneConnection(local=True)
        listener = await endpoints.TCP4ServerEndpoint(reactor, 0, interface=LOOPBACK).listen(incoming)
        report("READY", listener.getHost().port)
        local = await timed(reactor, incoming.connection)
        remote = await timed(reactor, dilated.connector_for(STREAM).connect(
            protocol.Factory.forProtocol(BoardPipe)
        ))
        await stream.forward(local, remote)
    finally:
        if listener is not None:
            await defer.maybeDeferred(listener.stopListening)
        await close_wormhole(reactor, wormhole)


async def run(reactor, args):
    operation = host(reactor, int(args.value)) if args.mode == "ui-host" else join(reactor, args.value)
    main = defer.ensureDeferred(operation)

    def watch_editor():
        # Raw reads allow interpreter shutdown even when the editor still has stdin open.
        try:
            os.read(sys.stdin.fileno(), 1)
        finally:
            reactor.callFromThread(main.cancel)

    threading.Thread(target=watch_editor, daemon=True).start()
    try:
        await main
    except defer.CancelledError:
        pass
    except WrongPasswordError:
        report("ERROR", "Invite code is incorrect or has already been used.")
    except defer.TimeoutError:
        report("ERROR", "Connection timed out. Check the code or ask for a fresh invite.")
    except Exception as error:
        report("ERROR", error or "Could not connect to Magic Wormhole.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("ui-host", "ui-join"))
    parser.add_argument("value")
    args = parser.parse_args()
    if args.mode == "ui-join":
        args.value = args.value.strip().lower()
        if not re.fullmatch(r"[1-9][0-9]{0,9}(?:-[a-z]{2,20}){3}", args.value):
            parser.error("Expected a Magic Wormhole invite code")
    task.react(lambda reactor: defer.ensureDeferred(run(reactor, args)))
