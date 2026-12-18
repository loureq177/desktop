#!/usr/bin/env python3
"""Borderless, freely resizable webcam overlay with live center-crop (GTK4 + GStreamer)."""

import signal
import sys

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gio", "2.0")
gi.require_version("GLib", "2.0")
gi.require_version("GLibUnix", "2.0")
gi.require_version("Gst", "1.0")
gi.require_version("Gtk", "4.0")

from gi.repository import Gdk, Gio, GLib, GLibUnix, Gst, Gtk  # noqa: E402

MIN_SIDE = 120
EDGE_GRAB = 14

_EDGE_CURSORS = {
    (True, False, True, False): (Gdk.SurfaceEdge.NORTH_WEST, "nwse-resize"),
    (False, True, True, False): (Gdk.SurfaceEdge.NORTH_EAST, "nesw-resize"),
    (True, False, False, True): (Gdk.SurfaceEdge.SOUTH_WEST, "nesw-resize"),
    (False, True, False, True): (Gdk.SurfaceEdge.SOUTH_EAST, "nwse-resize"),
    (True, False, False, False): (Gdk.SurfaceEdge.WEST, "ew-resize"),
    (False, True, False, False): (Gdk.SurfaceEdge.EAST, "ew-resize"),
    (False, False, True, False): (Gdk.SurfaceEdge.NORTH, "ns-resize"),
    (False, False, False, True): (Gdk.SurfaceEdge.SOUTH, "ns-resize"),
}


def edge_at(x: float, y: float, w: int, h: int) -> tuple[Gdk.SurfaceEdge | None, str]:
    """Return the resize edge and cursor name for a pointer point inside the window."""
    if w <= 0 or h <= 0:
        return None, "grab"
    left = x <= EDGE_GRAB
    right = x >= w - EDGE_GRAB
    top = y <= EDGE_GRAB
    bottom = y >= h - EDGE_GRAB
    return _EDGE_CURSORS.get((left, right, top, bottom), (None, "grab"))


def build_pipeline(device: str, mjpeg: bool) -> tuple[Gst.Pipeline, Gst.Element]:
    """Build a low-latency v4l2 -> gtk4paintablesink pipeline."""
    if mjpeg:
        desc = (
            "v4l2src name=src "
            "! image/jpeg,width=[640,1280],height=[360,720],framerate=[15/1,30/1] "
            "! jpegdec ! videoconvert ! queue leaky=downstream max-size-buffers=1 "
            "! gtk4paintablesink name=sink sync=false"
        )
    else:
        desc = (
            "v4l2src name=src ! videoconvert ! queue leaky=downstream max-size-buffers=1 "
            "! gtk4paintablesink name=sink sync=false"
        )
    pipeline = Gst.parse_launch(desc)
    assert isinstance(pipeline, Gst.Pipeline)
    src = pipeline.get_by_name("src")
    sink = pipeline.get_by_name("sink")
    assert src is not None and sink is not None
    src.set_property("device", device)
    return pipeline, sink


class WebcamApp(Gtk.Application):
    def __init__(self, device: str, width: int, height: int, title: str) -> None:
        super().__init__(application_id=None, flags=Gio.ApplicationFlags.NON_UNIQUE)
        self.device = device
        self.init_w = max(MIN_SIDE, width)
        self.init_h = max(MIN_SIDE, height)
        self.title = title
        self.pipeline: Gst.Pipeline | None = None
        self.picture: Gtk.Picture | None = None
        self.tried_raw = False

    def _start_pipeline(self, mjpeg: bool) -> None:
        self._stop_pipeline()
        pipeline, sink = build_pipeline(self.device, mjpeg=mjpeg)
        self.pipeline = pipeline
        if self.picture is not None:
            self.picture.set_paintable(sink.get_property("paintable"))
        bus = pipeline.get_bus()
        if bus is not None:
            bus.add_signal_watch()
            bus.connect("message::error", self._on_bus_error)
        pipeline.set_state(Gst.State.PLAYING)

    def _stop_pipeline(self) -> None:
        if self.pipeline is not None:
            bus = self.pipeline.get_bus()
            if bus is not None:
                bus.remove_signal_watch()
            self.pipeline.set_state(Gst.State.NULL)
            self.pipeline = None

    def _on_bus_error(self, _bus: Gst.Bus, _msg: Gst.Message) -> None:
        if not self.tried_raw:
            self.tried_raw = True
            self._start_pipeline(mjpeg=False)
        else:
            self.quit()

    def do_activate(self) -> None:
        css = Gtk.CssProvider()
        css.load_from_string("window { background: #000000; }")
        display = Gdk.Display.get_default()
        if display is not None:
            Gtk.StyleContext.add_provider_for_display(
                display, css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            )

        win = Gtk.ApplicationWindow(application=self)
        win.set_title(self.title)
        win.set_decorated(False)
        win.set_resizable(True)
        win.set_default_size(self.init_w, self.init_h)
        win.set_size_request(MIN_SIDE, MIN_SIDE)

        pic = Gtk.Picture()
        pic.set_content_fit(Gtk.ContentFit.COVER)
        pic.set_can_shrink(True)
        pic.set_hexpand(True)
        pic.set_vexpand(True)
        self.picture = pic

        motion = Gtk.EventControllerMotion()

        def on_motion(_ctrl: Gtk.EventControllerMotion, x: float, y: float) -> None:
            _edge, cursor = edge_at(x, y, win.get_width(), win.get_height())
            win.set_cursor_from_name(cursor)

        motion.connect("motion", on_motion)
        win.add_controller(motion)

        click = Gtk.GestureClick()
        click.set_button(Gdk.BUTTON_PRIMARY)

        def on_press(gesture: Gtk.GestureClick, _n_press: int, x: float, y: float) -> None:
            surface = win.get_surface()
            event = gesture.get_current_event()
            if not isinstance(surface, Gdk.Toplevel) or event is None:
                return
            device = event.get_device()
            if device is None:
                return
            edge, _cursor = edge_at(x, y, win.get_width(), win.get_height())
            if edge is not None:
                surface.begin_resize(edge, device, Gdk.BUTTON_PRIMARY, x, y, event.get_time())
            else:
                surface.begin_move(device, Gdk.BUTTON_PRIMARY, x, y, event.get_time())

        click.connect("pressed", on_press)
        win.add_controller(click)

        win.set_child(pic)
        win.connect("close-request", lambda _w: self._stop_pipeline() or False)
        self._start_pipeline(mjpeg=True)
        win.present()

    def do_shutdown(self) -> None:
        self._stop_pipeline()
        Gtk.Application.do_shutdown(self)


def main(argv: list[str]) -> int:
    if len(argv) < 4:
        print(f"usage: {argv[0]} DEVICE WIDTH HEIGHT [TITLE]", file=sys.stderr)
        return 2
    Gst.init(None)
    app = WebcamApp(
        device=argv[1],
        width=int(argv[2]),
        height=int(argv[3]),
        title=argv[4] if len(argv) > 4 else "WebcamOverlay",
    )
    for sig in (signal.SIGINT, signal.SIGTERM):
        GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, sig, lambda: app.quit() or False)
    return app.run([])


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
