import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

//! Minimum seconds between two refresh presses.
const COOLDOWN_SECONDS = 60;

//! Sumbul Refresh: one button that fetches fresh usage from the relay and hands it to the
//! Sumbul Watch face through a private complication. Opened by holding the face's mascot.
class RefreshApp extends Application.AppBase {
    var fromFace as Boolean = false;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
        fromFace = state != null && state[:launchedFromComplication] != null;
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var ctl = new RefreshController();
        return [new RefreshView(ctl), new RefreshDelegate(ctl)];
    }
}

//! States: "idle", "busy", "done", "error". Cooldown is tracked separately in storage so it
//! survives closing and reopening the app.
class RefreshController {
    var status as String = "idle";
    private var _fetcher as UsageFetcher?;
    private var _ticker as Timer.Timer?;

    function initialize() {
    }

    //! Seconds left before the button can be pressed again (0 = ready).
    function cooldown() as Number {
        var last = Storage.getValue("lastPress");
        if (!(last instanceof Number)) {
            return 0;
        }
        var left = (last as Number) + COOLDOWN_SECONDS - Time.now().value();
        return left > COOLDOWN_SECONDS ? 0 : (left < 0 ? 0 : left);  // clock moved back: allow
    }

    function canPress() as Boolean {
        return !status.equals("busy") && cooldown() == 0;
    }

    function press() as Void {
        if (!canPress()) {
            return;
        }
        Storage.setValue("lastPress", Time.now().value());
        status = "busy";
        startTicker();
        _fetcher = new UsageFetcher(method(:onData));
        (_fetcher as UsageFetcher).start();
        WatchUi.requestUpdate();
    }

    function onData(data as Dictionary) as Void {
        UsageStore.save(data);
        var value = UsageLink.encode(data);
        if (value != null) {
            Complications.updateComplication(UsageLink.COMPLICATION_ID, {:value => value});
            status = "done";
        } else {
            status = "error";
        }
        WatchUi.requestUpdate();
        var app = Application.getApp() as RefreshApp;
        if (status.equals("done") && app.fromFace) {
            // Back to the watch face, which now shows the new numbers.
            stopTicker();
            _ticker = new Timer.Timer();
            (_ticker as Timer.Timer).start(method(:exit), 1200, false);
        }
    }

    function exit() as Void {
        System.exit();
    }

    //! Redraw every second while busy or cooling down so the countdown moves.
    private function startTicker() as Void {
        stopTicker();
        _ticker = new Timer.Timer();
        (_ticker as Timer.Timer).start(method(:tick), 1000, true);
    }

    private function stopTicker() as Void {
        if (_ticker != null) {
            (_ticker as Timer.Timer).stop();
            _ticker = null;
        }
    }

    function tick() as Void {
        if (!status.equals("busy") && cooldown() == 0) {
            stopTicker();
        }
        WatchUi.requestUpdate();
    }

    function ensureTicker() as Void {
        if (_ticker == null && cooldown() > 0) {
            startTicker();
        }
    }
}

class RefreshDelegate extends WatchUi.BehaviorDelegate {
    private var _ctl as RefreshController;

    function initialize(ctl as RefreshController) {
        BehaviorDelegate.initialize();
        _ctl = ctl;
    }

    //! START button.
    function onSelect() as Boolean {
        _ctl.press();
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var xy = evt.getCoordinates();
        var b = RefreshView.button();
        if (xy[0] >= b[0] && xy[0] <= b[0] + b[2] && xy[1] >= b[1] && xy[1] <= b[1] + b[3]) {
            _ctl.press();
            return true;
        }
        return false;
    }
}
