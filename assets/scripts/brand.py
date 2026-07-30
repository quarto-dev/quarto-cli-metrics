"""Read the resolved Quarto brand and expose it to plotnine and great_tables.

Quarto writes the resolved format, including both the light and the dark
brand, to the file named by QUARTO_EXECUTE_INFO. Reading it here keeps every
colour and font in _brand.yml and out of the .qmd sources.
"""

import json
import os
import pathlib

import matplotlib.font_manager as fm
import pyfonts
from great_tables import GT, loc, style
from plotnine import element_blank, element_line, element_rect, element_text, theme, theme_minimal


def get_brand_info() -> dict:
    raw = os.environ.get("QUARTO_EXECUTE_INFO", "")
    if not raw:
        return {}
    path = pathlib.Path(raw)
    if path.is_file():
        return json.loads(path.read_text())
    return json.loads(raw)


def _brand_data(brand_mode: str = "light") -> dict:
    info = get_brand_info()
    brand = info.get("format", {}).get("render", {}).get("brand", {})
    if not brand:
        raise ValueError(
            "No brand configuration found in QUARTO_EXECUTE_INFO. "
            "Is _brand.yml present and is this running under `quarto render`?"
        )
    if brand_mode not in brand:
        brand_mode = next(iter(brand))
    return brand[brand_mode].get("data", {})


def _font_family(spec) -> str:
    """Typography entries resolve to either a family name or a dict of properties."""
    if isinstance(spec, dict):
        return spec.get("family", "")
    return spec or ""


def _col_mix(a: str, b: str, amount: float = 0.25) -> str:
    """Blend two hex colours. amount=0 returns a, amount=1 returns b."""
    ra, ga, ba = int(a[1:3], 16), int(a[3:5], 16), int(a[5:7], 16)
    rb, gb, bb = int(b[1:3], 16), int(b[3:5], 16), int(b[5:7], 16)
    r = int(ra + (rb - ra) * amount)
    g = int(ga + (gb - ga) * amount)
    b_val = int(ba + (bb - ba) * amount)
    return f"#{r:02x}{g:02x}{b_val:02x}"


def configure_brand_fonts() -> None:
    info = get_brand_info()
    brand = info.get("format", {}).get("render", {}).get("brand", {})
    modes = [m for m in ["light", "dark"] if m in brand]
    doc_dir = pathlib.Path(info.get("document-path", "")).parent

    for mode in modes:
        fonts = brand[mode].get("data", {}).get("typography", {}).get("fonts", [])
        for font_spec in fonts:
            family = font_spec.get("family", "")
            source = font_spec.get("source", "")
            if not family or not source or source == "system":
                continue

            if source == "file":
                files = font_spec.get("files", [])
                if isinstance(files, dict):
                    files = [files]
                for f in files:
                    fp = f.get("path", "") if isinstance(f, dict) else str(f)
                    resolved = doc_dir / fp
                    if resolved.exists():
                        fm.fontManager.addfont(str(resolved))
                continue

            if source == "bunny":
                font_props = pyfonts.load_bunny_font(family)
            elif source == "google":
                font_props = pyfonts.load_google_font(family)
            else:
                continue
            fm.fontManager.addfont(font_props.get_file())


def get_brand_palette(brand_mode: str = "light") -> list[str]:
    palette = _brand_data(brand_mode).get("color", {}).get("palette", {})
    return list(palette.values())


def brand_colour(name: str, brand_mode: str = "light") -> str:
    """Resolve a palette entry, or a semantic colour, to a hex value.

    Semantic names such as "success" may themselves reference a palette entry,
    so resolve one level of indirection.
    """
    colours = _brand_data(brand_mode).get("color", {})
    palette = colours.get("palette", {})

    value = palette.get(name, colours.get(name))
    if value is None:
        raise KeyError(f"'{name}' is not defined in the {brand_mode} brand colours.")
    return palette.get(value, value)


def brand_ramp(n: int, brand_mode: str = "light") -> list[str]:
    """Return n colours spanning the categorical palette.

    The downloads chart has one series per Quarto minor version, which already
    outnumbers the palette, so interpolate between its anchors rather than
    recycling them.
    """
    anchors = [
        brand_colour(name, brand_mode)
        for name in ["blue", "sky-blue", "green", "yellow", "orange", "vermillion"]
    ]
    if n <= 0:
        return []
    if n == 1:
        return [anchors[0]]

    ramp = []
    for i in range(n):
        position = i * (len(anchors) - 1) / (n - 1)
        low = int(position)
        high = min(low + 1, len(anchors) - 1)
        ramp.append(_col_mix(anchors[low], anchors[high], position - low))

    if brand_mode == "dark":
        # The palette is tuned for a white background; lift it towards the
        # foreground so the darkest anchors stay readable on the dark one.
        foreground = brand_colour("foreground", brand_mode)
        ramp = [_col_mix(colour, foreground, 0.2) for colour in ramp]

    return ramp


def theme_brand(base_size: int = 11, brand_mode: str = "light") -> theme:
    """The dashboard's plotnine theme, driven by the brand."""
    brand_data = _brand_data(brand_mode)
    colors = brand_data.get("color", {})
    typography = brand_data.get("typography", {})
    palette = colors.get("palette", {})

    ink = palette.get(colors.get("foreground"), colors.get("foreground", "black"))
    paper = palette.get(colors.get("background"), colors.get("background", "white"))
    accent = _col_mix(ink, paper, 0.25)
    base_family = _font_family(typography.get("base"))
    heading_family = _font_family(typography.get("headings"))

    base_line_size = base_size / 22
    grid_major_colour = _col_mix(ink, paper, 0.8)
    grid_minor_colour = _col_mix(ink, paper, 0.9)

    return theme_minimal(base_size=base_size, base_family=base_family) + theme(
        plot_background=element_rect(fill=paper, colour="none"),
        panel_background=element_rect(fill=paper, colour="none"),
        panel_grid_major=element_line(colour=grid_major_colour, size=base_line_size),
        panel_grid_minor=element_line(colour=grid_minor_colour, size=base_line_size * 0.5),
        panel_grid_major_x=element_blank(),
        panel_grid_minor_x=element_blank(),
        text=element_text(colour=ink),
        axis_title=element_text(family=heading_family),
        axis_line=element_line(colour=accent),
        axis_ticks=element_line(colour=accent),
        axis_ticks_minor=element_blank(),
        plot_title=element_text(family=heading_family, colour=accent, size=base_size * 2),
        plot_subtitle=element_text(colour=ink),
        legend_position="top",
        legend_title=element_text(family=heading_family, colour=accent),
        legend_background=element_rect(fill=paper, colour="none"),
        legend_key=element_rect(fill=paper, colour="none"),
    )


def gt_brand(data, brand_mode: str = "light") -> GT:
    brand_data = _brand_data(brand_mode)
    colors = brand_data.get("color", {})
    typography = brand_data.get("typography", {})
    palette = colors.get("palette", {})

    ink = palette.get(colors.get("foreground"), colors.get("foreground", "black"))
    paper = palette.get(colors.get("background"), colors.get("background", "white"))
    accent = _col_mix(ink, paper, 0.25)
    base_family = _font_family(typography.get("base"))
    heading_family = _font_family(typography.get("headings"))
    header = brand_colour("primary", brand_mode)

    return (
        GT(data)
        .tab_options(
            table_font_names=base_family,
            table_font_color=ink,
            table_background_color=paper,
            column_labels_background_color=header,
            column_labels_font_weight="bold",
            table_body_border_top_color=accent,
            table_body_border_bottom_color=accent,
        )
        .tab_style(
            style=style.text(font=heading_family, color=paper, weight="bold"),
            locations=loc.column_labels(),
        )
    )
