import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//!          [mascot]
//!   [SESSION]      14%
//!   [WEEKLY]       22%
//!     [UPDATED 4M AGO]
//!   ┌──────────────────┐
//!   │     REFRESH      │   inverted when ready, outlined while busy / cooling down
//!   └──────────────────┘
class RefreshView extends WatchUi.View {
    private var _ctl as RefreshController;
    private var _fontS as Graphics.FontType?;
    private var _fontL as Graphics.FontType?;

    function initialize(ctl as RefreshController) {
        View.initialize();
        _ctl = ctl;
    }

    //! Button rectangle [x, y, w, h], shared with the tap handler.
    static function button() as [Number, Number, Number, Number] {
        var s = System.getDeviceSettings();
        var w = s.screenWidth * 64 / 100;
        var h = s.screenHeight * 17 / 100;
        return [(s.screenWidth - w) / 2, s.screenHeight * 64 / 100, w, h];
    }

    function onLayout(dc as Graphics.Dc) as Void {
        _fontS = WatchUi.loadResource(Rez.Fonts.MonoS) as Graphics.FontType;
        _fontL = WatchUi.loadResource(Rez.Fonts.MonoL) as Graphics.FontType;
    }

    function onShow() as Void {
        _ctl.ensureTicker();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        var fs = _fontS as Graphics.FontType;
        var fl = _fontL as Graphics.FontType;
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Ui.FG, Ui.BG);
        dc.clear();

        var scale = w / 65;
        Ui.drawMascot(dc, cx, h * 9 / 100, scale);

        if (UsageStore.usage() != null) {
            var left = w * 20 / 100;
            var right = w - left;
            drawRow(dc, fs, fl, left, right, h * 31 / 100, "SESSION", UsageStore.window("session"));
            drawRow(dc, fs, fl, left, right, h * 43 / 100, "WEEKLY", UsageStore.window("weekly"));
        } else {
            dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
            Ui.drawText(dc, cx, h * 38 / 100, fs, "NO DATA YET", Graphics.TEXT_JUSTIFY_CENTER);
        }

        Ui.drawTag(dc, cx, h * 55 / 100, fs, statusText(), Graphics.TEXT_JUSTIFY_CENTER);

        var b = button();
        var label = "REFRESH";
        var wait = _ctl.cooldown();
        if (_ctl.status.equals("busy")) {
            label = "FETCHING";
        } else if (wait > 0) {
            label = "WAIT " + wait + "S";
        }
        if (_ctl.canPress()) {
            dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(b[0], b[1], b[2], b[3]);
            dc.setColor(Ui.BG, Graphics.COLOR_TRANSPARENT);
        } else {
            dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(b[0], b[1], b[2], b[3]);
            dc.setColor(Ui.BG, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(b[0] + 3, b[1] + 3, b[2] - 6, b[3] - 6);
            dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
        }
        Ui.drawText(dc, cx, b[1] + b[3] / 2, fs, label, Graphics.TEXT_JUSTIFY_CENTER);
    }

    private function statusText() as String {
        if (_ctl.status.equals("busy")) {
            return "ASKING RELAY";
        }
        var err = UsageStore.errorText();
        if (_ctl.status.equals("error") && err != null) {
            return "! " + err.toUpper();
        }
        if (UsageStore.usage() == null) {
            return "PRESS REFRESH";
        }
        return "UPDATED " + UsageStore.age().toUpper();
    }

    //! [SESSION]        27%   (same style as the face; mono_l only has digits and %)
    private function drawRow(dc as Graphics.Dc, fs as Graphics.FontType, fl as Graphics.FontType,
                             left as Number, right as Number, cy as Number,
                             label as String, win as Dictionary?) as Void {
        Ui.drawTag(dc, left, cy, fs, label, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
        Ui.drawText(dc, right, cy, fl, UsageStore.pct(win) + "%", Graphics.TEXT_JUSTIFY_RIGHT);
    }
}
