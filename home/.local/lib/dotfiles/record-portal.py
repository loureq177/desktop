#!/usr/bin/env python3
"""Record a window, workspace, region, or monitor via xdg-desktop-portal ScreenCast + PipeWire + GStreamer.

Because capture uses PipeWire's portal stream instead of a fixed monitor rectangle, a recorded
window or workspace keeps recording cleanly even when moved or covered by other windows.
"""

import argparse
import contextlib
import os
import secrets
import signal
import sys
from pathlib import Path

import gi

gi.require_version("Gio", "2.0")
gi.require_version("GLib", "2.0")
gi.require_version("GLibUnix", "2.0")
gi.require_version("Gst", "1.0")

from gi.repository import Gio, GLib, GLibUnix, Gst  # noqa: E402

PORTAL_BUS = "org.freedesktop.portal.Desktop"
PORTAL_PATH = "/org/freedesktop/portal/desktop"
SCREENCAST_IFACE = "org.freedesktop.portal.ScreenCast"
REQUEST_IFACE = "org.freedesktop.portal.Request"
SESSION_IFACE = "org.freedesktop.portal.Session"

EXIT_CANCELLED = 3


def request_path(bus: Gio.DBusConnection, token: str) -> str:
    sender = (bus.get_unique_name() or "").lstrip(":").replace(".", "_")
    return f"/org/freedesktop/portal/desktop/request/{sender}/{token}"


def portal_call(
    bus: Gio.DBusConnection,
    method: str,
    params: GLib.Variant,
    token: str,
) -> tuple[int, dict[str, object]]:
    """Invoke a portal method and wait for its Request::Response signal."""
    loop = GLib.MainLoop()
    result: list[tuple[int, dict[str, object]]] = []
    req_path = request_path(bus, token)

    def on_response(
        _conn: Gio.DBusConnection,
        _sender: str,
        _path: str,
        _iface: str,
        _sig: str,
        args: GLib.Variant,
    ) -> None:
        code, data = args.unpack()
        result.append((int(code), dict(data)))
        loop.quit()

    sub_id = bus.signal_subscribe(
        PORTAL_BUS,
        REQUEST_IFACE,
        "Response",
        req_path,
        None,
        Gio.DBusSignalFlags.NO_MATCH_RULE,
        on_response,
    )
    try:
        bus.call_sync(
            PORTAL_BUS,
            PORTAL_PATH,
            SCREENCAST_IFACE,
            method,
            params,
            None,
            Gio.DBusCallFlags.NONE,
            10000,
            None,
        )
        loop.run()
    finally:
        bus.signal_unsubscribe(sub_id)

    if not result:
        return 2, {}
    return result[0]


def pick_portal_stream(bus: Gio.DBusConnection) -> tuple[str, int, int] | None:
    """Open Hyprland's portal share picker and return (session_handle, node_id, pw_fd)."""
    tok = f"rec_{secrets.token_hex(6)}"
    sess_tok = f"sess_{secrets.token_hex(6)}"
    code, data = portal_call(
        bus,
        "CreateSession",
        GLib.Variant(
            "(a{sv})",
            (
                {
                    "handle_token": GLib.Variant("s", tok),
                    "session_handle_token": GLib.Variant("s", sess_tok),
                },
            ),
        ),
        tok,
    )
    session_handle = str(data.get("session_handle", ""))
    if code != 0 or not session_handle:
        return None

    try:
        tok2 = f"rec_{secrets.token_hex(6)}"
        code, _ = portal_call(
            bus,
            "SelectSources",
            GLib.Variant(
                "(oa{sv})",
                (
                    session_handle,
                    {
                        "handle_token": GLib.Variant("s", tok2),
                        "types": GLib.Variant("u", 7),  # 1=MONITOR | 2=WINDOW | 4=VIRTUAL (workspace/region)
                        "multiple": GLib.Variant("b", False),
                        "cursor_mode": GLib.Variant("u", 2),  # 2 = EMBEDDED
                    },
                ),
            ),
            tok2,
        )
        if code != 0:
            close_session(bus, session_handle)
            return None

        tok3 = f"rec_{secrets.token_hex(6)}"
        code, data = portal_call(
            bus,
            "Start",
            GLib.Variant(
                "(osa{sv})",
                (session_handle, "", {"handle_token": GLib.Variant("s", tok3)}),
            ),
            tok3,
        )
        streams = data.get("streams") if code == 0 else None
        if not isinstance(streams, (list, tuple)) or not streams:
            close_session(bus, session_handle)
            return None
        node_id = int(streams[0][0])

        reply, fd_list = bus.call_with_unix_fd_list_sync(
            PORTAL_BUS,
            PORTAL_PATH,
            SCREENCAST_IFACE,
            "OpenPipeWireRemote",
            GLib.Variant("(oa{sv})", (session_handle, {})),
            None,
            Gio.DBusCallFlags.NONE,
            10000,
            None,
            None,
        )
        fd_idx = int(reply.unpack()[0])
        if fd_list is None:
            close_session(bus, session_handle)
            return None
        pw_fd = fd_list.get(fd_idx)
        return session_handle, node_id, pw_fd
    except Exception:
        close_session(bus, session_handle)
        raise


def close_session(bus: Gio.DBusConnection, session_handle: str) -> None:
    if not session_handle:
        return
    with contextlib.suppress(Exception):
        bus.call_sync(
            PORTAL_BUS,
            session_handle,
            SESSION_IFACE,
            "Close",
            None,
            None,
            Gio.DBusCallFlags.NONE,
            2000,
            None,
        )


def choose_video_encoder(preferred: str) -> str:
    if preferred == "nvenc" and Gst.ElementFactory.find("nvh264enc") is not None:
        return "nvh264enc preset=low-latency-hq rc-mode=vbr bitrate=6000 gop-size=60"
    return "x264enc speed-preset=ultrafast tune=zerolatency bitrate=6000 key-int-max=60"


def build_pipeline_desc(
    pw_fd: int,
    node_id: int,
    output_path: str,
    audio_source: str,
    encoder: str,
) -> str:
    enc = choose_video_encoder(encoder)
    escaped_out = output_path.replace("\\", "\\\\").replace('"', '\\"')
    video = (
        f"pipewiresrc fd={pw_fd} path={node_id} do-timestamp=true keepalive-time=1000 "
        "! videoconvert ! video/x-raw,format=I420 "
        f"! {enc} ! h264parse ! queue ! mux. "
        f'mp4mux name=mux faststart=true ! filesink location="{escaped_out}"'
    )
    if not audio_source:
        return video
    escaped_audio = audio_source.replace("\\", "\\\\").replace('"', '\\"')
    audio = (
        f' pulsesrc device="{escaped_audio}" do-timestamp=true '
        "! audio/x-raw,rate=48000,channels=2 ! audioconvert ! audioresample "
        "! avenc_aac bitrate=192000 ! aacparse ! queue ! mux."
    )
    return video + audio


def write_marker(path: str, text: str) -> None:
    if not path:
        return
    p = Path(path)
    tmp = p.with_suffix(p.suffix + f".tmp.{os.getpid()}")
    tmp.write_text(text + "\n", encoding="utf-8")
    tmp.replace(p)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Record a PipeWire portal stream (window, workspace, region, or monitor)")
    parser.add_argument("--output", required=True)
    parser.add_argument("--audio-source", default="")
    parser.add_argument("--encoder", default="auto", choices=("auto", "nvenc", "x264"))
    parser.add_argument("--ready-file", default="")
    parser.add_argument("--wait-go", action="store_true")
    args = parser.parse_args(argv[1:])

    Gst.init(None)
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    picked = pick_portal_stream(bus)
    if picked is None:
        return EXIT_CANCELLED
    session_handle, node_id, pw_fd = picked

    try:
        if args.wait_go:
            wait_loop = GLib.MainLoop()
            go_flag = [False]

            def on_go() -> bool:
                go_flag[0] = True
                wait_loop.quit()
                return False

            def on_abort() -> bool:
                wait_loop.quit()
                return False

            s_usr = GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, on_go)
            s_int = GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, on_abort)
            s_term = GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, on_abort)
            write_marker(args.ready_file, "READY")
            try:
                wait_loop.run()
            finally:
                GLib.source_remove(s_usr)
                GLib.source_remove(s_int)
                GLib.source_remove(s_term)
            if not go_flag[0]:
                return EXIT_CANCELLED

        desc = build_pipeline_desc(
            pw_fd=pw_fd,
            node_id=node_id,
            output_path=args.output,
            audio_source=args.audio_source,
            encoder=args.encoder,
        )
        pipeline = Gst.parse_launch(desc)
        assert isinstance(pipeline, Gst.Pipeline)

        run_loop = GLib.MainLoop()
        stopping = [False]
        exit_code = [0]

        def stop_recording() -> bool:
            if not stopping[0]:
                stopping[0] = True
                pipeline.send_event(Gst.Event.new_eos())
                GLib.timeout_add(4000, lambda: run_loop.quit() or False)
            return False

        def on_bus_msg(_bus: Gst.Bus, msg: Gst.Message) -> None:
            if msg.type == Gst.MessageType.EOS:
                run_loop.quit()
            elif msg.type == Gst.MessageType.ERROR:
                err, dbg = msg.parse_error()
                print(f"record-portal: {err} ({dbg})", file=sys.stderr)
                exit_code[0] = 1
                run_loop.quit()

        gst_bus = pipeline.get_bus()
        assert gst_bus is not None
        gst_bus.add_signal_watch()
        gst_bus.connect("message", on_bus_msg)

        for sig in (signal.SIGINT, signal.SIGTERM):
            GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, sig, stop_recording)

        if pipeline.set_state(Gst.State.PLAYING) == Gst.StateChangeReturn.FAILURE:
            return 1
        write_marker(args.ready_file, "STARTED")
        try:
            run_loop.run()
        finally:
            gst_bus.remove_signal_watch()
            pipeline.set_state(Gst.State.NULL)
        return exit_code[0]
    finally:
        with contextlib.suppress(OSError):
            os.close(pw_fd)
        close_session(bus, session_handle)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
