#!/usr/bin/env python3
import argparse
import asyncio
import signal


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    except (ConnectionError, asyncio.CancelledError):
        pass
    finally:
        try:
            writer.close()
        except Exception:
            pass


async def handle(client_reader, client_writer, target_host, target_port):
    try:
        target_reader, target_writer = await asyncio.open_connection(
            target_host, target_port
        )
    except OSError:
        client_writer.close()
        return

    tasks = [
        asyncio.create_task(pipe(client_reader, target_writer)),
        asyncio.create_task(pipe(target_reader, client_writer)),
    ]
    _, pending = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    for task in pending:
        task.cancel()
    await asyncio.gather(*tasks, return_exceptions=True)
    target_writer.close()
    client_writer.close()


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bind", required=True)
    parser.add_argument("--target", required=True)
    parser.add_argument("--ports", nargs="+", required=True)
    args = parser.parse_args()

    servers = []
    for pair in args.ports:
        listen_port, target_port = (int(value) for value in pair.split(":", 1))
        server = await asyncio.start_server(
            lambda reader, writer, port=target_port: handle(
                reader, writer, args.target, port
            ),
            args.bind,
            listen_port,
            reuse_address=True,
        )
        servers.append(server)

    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, stop.set)

    print(
        "forwarding "
        + ", ".join(f"{args.bind}:{pair.split(':', 1)[0]}" for pair in args.ports)
        + f" -> {args.target}",
        flush=True,
    )
    await stop.wait()

    for server in servers:
        server.close()
    await asyncio.gather(*(server.wait_closed() for server in servers))


if __name__ == "__main__":
    asyncio.run(main())
