"""Simple tray icon generation (no external image assets required)."""

from __future__ import annotations


def make_tray_icon(*, connected: bool = False, error: bool = False):
    """Return a PIL Image for pystray, or None if Pillow is unavailable."""
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        return None

    size = 64
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    # Monochrome bolt-in-circle feel for the notification area.
    if error:
        fill = (180, 50, 50, 255)
    elif connected:
        fill = (30, 30, 30, 255)
    else:
        fill = (90, 90, 90, 255)
    margin = 4
    draw.ellipse([margin, margin, size - margin, size - margin], outline=fill, width=4)
    if connected:
        draw.ellipse([margin + 8, margin + 8, size - margin - 8, size - margin - 8], fill=fill)
    # Lightning bolt (simple polygon)
    bolt = [
        (30, 12),
        (22, 34),
        (30, 34),
        (26, 52),
        (44, 28),
        (34, 28),
        (40, 12),
    ]
    bolt_fill = (255, 255, 255, 255) if connected else fill
    draw.polygon(bolt, fill=bolt_fill)
    return img
