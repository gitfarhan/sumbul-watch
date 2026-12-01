import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

//! Brutalist black/white drawing helpers shared by the glance and the full view.
(:glance)
module Ui {
    const FG = Graphics.COLOR_WHITE;
    const BG = Graphics.COLOR_BLACK;

    //! 12x8 pixel mascot, one bitmask per row (leftmost pixel = bit 11).
    const MASCOT_W = 12;

    function mascotRows() as Array<Number> {
        return [2046, 1782, 1782, 4095, 4095, 2046, 1290, 1290];
    }

    //! Draw the mascot centered on cx with its top at y, each pixel `scale` px square.
    function drawMascot(dc as Graphics.Dc, cx as Number, y as Number, scale as Number) as Void {
        var rows = mascotRows();
        var x0 = cx - (MASCOT_W * scale) / 2;
        dc.setColor(FG, Graphics.COLOR_TRANSPARENT);
        for (var r = 0; r < rows.size(); r++) {
            var bits = rows[r];
            var c = 0;
            while (c < MASCOT_W) {
                if (((bits >> (MASCOT_W - 1 - c)) & 1) == 1) {
                    var start = c;
                    while (c < MASCOT_W && ((bits >> (MASCOT_W - 1 - c)) & 1) == 1) {
                        c++;
                    }
                    dc.fillRectangle(x0 + start * scale, y + r * scale, (c - start) * scale, scale);
                } else {
                    c++;
                }
            }
        }
    }

    //! Outlined box with `segments` solid blocks; filled blocks = pct.
    function drawBar(dc as Graphics.Dc, x as Number, y as Number, w as Number, h as Number,
                     pct as Number, segments as Number, border as Number) as Void {
        dc.setColor(FG, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x, y, w, h);
        dc.setColor(BG, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x + border, y + border, w - 2 * border, h - 2 * border);

        var pad = border + 2;
        var gap = 2;
        var innerW = w - 2 * pad;
        var segW = (innerW - gap * (segments - 1)) / segments;
        var p = pct < 0 ? 0 : (pct > 100 ? 100 : pct);
        var filled = (p * segments + 50) / 100;
        if (p > 0 && filled == 0) {
            filled = 1;  // never show an empty bar for non-zero usage
        }
        // Center the segment run so leftover pixels split evenly.
        var used = segW * segments + gap * (segments - 1);
        var sx = x + pad + (innerW - used) / 2;
        dc.setColor(FG, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < filled; i++) {
            dc.fillRectangle(sx + i * (segW + gap), y + pad, segW, h - 2 * pad);
        }
    }

    //! White box with black text (an inverted "tag"), vertically centered on cy.
    //! Returns the tag width.
    function drawTag(dc as Graphics.Dc, x as Number, cy as Number, font as Graphics.FontType,
                     text as String, justify as Number) as Number {
        var tw = dc.getTextWidthInPixels(text, font);
        var padX = 6;
        var bw = tw + 2 * padX;
        var bh = capHeight(dc, font) + 10;
        var bx = x;
        if (justify == Graphics.TEXT_JUSTIFY_CENTER) {
            bx = x - bw / 2;
        } else if (justify == Graphics.TEXT_JUSTIFY_RIGHT) {
            bx = x - bw;
        }
        dc.setColor(FG, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(bx, cy - bh / 2, bw, bh);
        dc.setColor(BG, Graphics.COLOR_TRANSPARENT);
        drawText(dc, bx + padX, cy, font, text, Graphics.TEXT_JUSTIFY_LEFT);
        return bw;
    }

    //! Text vertically centered on its capitals (bitmap fonts carry extra line spacing).
    function drawText(dc as Graphics.Dc, x as Number, cy as Number, font as Graphics.FontType,
                      text as String, justify as Number) as Void {
        dc.drawText(x, cy, font, text, justify | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function capHeight(dc as Graphics.Dc, font as Graphics.FontType) as Number {
        return (dc.getFontHeight(font) * 55) / 100;
    }
}
