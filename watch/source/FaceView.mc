import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

//! Brutalist watch face. Time and date use the same small mono font as every other label,
//! so the Claude usage bars stay the visual focus.
//!
//!   14:32   [mascot]   TUE 01
//!   [SESSION]            14%
//!   [■■■                   ]
//!   > RESET 3H 42M
//!   [WEEKLY]             14%
//!   ...
//!         [UPDATED 4M AGO]
class FaceView extends WatchUi.WatchFace {
    private var _fontS as Graphics.FontType?;
    private var _fontL as Graphics.FontType?;
    private var _sleeping as Boolean = false;

    function initialize() {
        WatchFace.initialize();
    }

    function onLayout(dc as Graphics.Dc) as Void {
        _fontS = WatchUi.loadResource(Rez.Fonts.MonoS) as Graphics.FontType;
        _fontL = WatchUi.loadResource(Rez.Fonts.MonoL) as Graphics.FontType;
    }

    function onEnterSleep() as Void {
        _sleeping = true;
        WatchUi.requestUpdate();
    }

    function onExitSleep() as Void {
        _sleeping = false;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Ui.FG, Ui.BG);
        dc.clear();
        if (_sleeping && System.getDeviceSettings().requiresBurnInProtection) {
            drawAlwaysOn(dc);
        } else {
            drawFull(dc);
        }
    }

    private function drawFull(dc as Graphics.Dc) as Void {
        var fs = _fontS as Graphics.FontType;
        var fl = _fontL as Graphics.FontType;
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var left = w * 16 / 100;
        var right = w - left;

        // Header row: time | mascot | date, all the same small size.
        var scale = w / 65;
        var mascotY = h * 9 / 100;
        var headerCy = mascotY + 4 * scale;
        var gap = 6 * scale + 14;
        Ui.drawMascot(dc, cx, mascotY, scale);
        dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
        Ui.drawText(dc, cx - gap, headerCy, fs, timeText(), Graphics.TEXT_JUSTIFY_RIGHT);
        Ui.drawText(dc, cx + gap, headerCy, fs, dateText(), Graphics.TEXT_JUSTIFY_LEFT);

        if (UsageStore.usage() == null) {
            var msg = UsageStore.errorText();
            Ui.drawText(dc, cx, h / 2, fs, msg == null ? "WAITING FOR DATA" : msg.toUpper(),
                Graphics.TEXT_JUSTIFY_CENTER);
            return;
        }

        drawBlock(dc, fs, fl, left, right, h * 25 / 100, "SESSION", UsageStore.window("session"));
        drawBlock(dc, fs, fl, left, right, h * 53 / 100, "WEEKLY", UsageStore.window("weekly"));

        var status = "UPDATED " + UsageStore.age().toUpper();
        var err = UsageStore.errorText();
        if (err != null) {
            status = "! " + err.toUpper();
        }
        Ui.drawTag(dc, cx, h * 85 / 100, fs, status, Graphics.TEXT_JUSTIFY_CENTER);
    }

    //! [TAG]            14%
    //! [■■■■■               ]
    //! > RESET 3H 42M
    private function drawBlock(dc as Graphics.Dc, fs as Graphics.FontType, fl as Graphics.FontType,
                               left as Number, right as Number, y as Number,
                               label as String, win as Dictionary?) as Void {
        var p = UsageStore.pct(win);
        var rowCy = y + 18;
        Ui.drawTag(dc, left, rowCy, fs, label, Graphics.TEXT_JUSTIFY_LEFT);
        dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
        Ui.drawText(dc, right, rowCy, fl, p + "%", Graphics.TEXT_JUSTIFY_RIGHT);

        var barY = y + 42;
        Ui.drawBar(dc, left, barY, right - left, 24, p, 20, 3);

        dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
        Ui.drawText(dc, left, barY + 24 + 16, fs, "> RESET " + UsageStore.untilReset(win).toUpper(),
            Graphics.TEXT_JUSTIFY_LEFT);
    }

    //! AMOLED always-on: only a few lines of thin text, shifted every minute against burn-in.
    private function drawAlwaysOn(dc as Graphics.Dc) as Void {
        var fs = _fontS as Graphics.FontType;
        var w = dc.getWidth();
        var h = dc.getHeight();
        var minute = System.getClockTime().min;
        var dx = (minute % 5) * 6 - 12;
        var dy = ((minute / 5) % 5) * 6 - 12;
        var cx = w / 2 + dx;
        var lh = dc.getFontHeight(fs);
        var y = h / 2 - lh + dy;

        dc.setColor(Ui.FG, Graphics.COLOR_TRANSPARENT);
        Ui.drawText(dc, cx, y - lh, fs, timeText() + "  " + dateText(), Graphics.TEXT_JUSTIFY_CENTER);
        if (UsageStore.usage() != null) {
            Ui.drawText(dc, cx, y + lh / 2, fs, "5H " + pad3(UsageStore.pct(UsageStore.window("session"))) + "%",
                Graphics.TEXT_JUSTIFY_CENTER);
            Ui.drawText(dc, cx, y + lh * 3 / 2, fs, "7D " + pad3(UsageStore.pct(UsageStore.window("weekly"))) + "%",
                Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    // ---------- formatting ----------

    private function timeText() as String {
        var t = System.getClockTime();
        var hour = t.hour;
        if (!System.getDeviceSettings().is24Hour) {
            hour = hour % 12;
            if (hour == 0) {
                hour = 12;
            }
        }
        return hour.format("%02d") + ":" + t.min.format("%02d");
    }

    private function dateText() as String {
        var d = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        return (d.day_of_week as String).toUpper() + " " + (d.day as Number).format("%02d");
    }

    private function pad3(n as Number) as String {
        return n.format("%3d");
    }
}
