import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

//! Background refresh interval in minutes, baked in at build time from REFRESH_MINUTES in .env
//! (see watch/tools/build_sideload.sh). Garmin's minimum is 5 minutes.
const DEFAULT_REFRESH_MINUTES = 15;

(:background)
class ClaudeUsageApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        ensureSchedule();
        return [new FaceView(), new FaceDelegate()];
    }

    function getServiceDelegate() as [System.ServiceDelegate] {
        return [new UsageServiceDelegate()];
    }

    //! Called in the foreground with the result of a background fetch.
    function onBackgroundData(data as Application.PersistableType) as Void {
        if (data instanceof Dictionary) {
            UsageStore.save(data as Dictionary);
        }
        WatchUi.requestUpdate();
    }

    function onSettingsChanged() as Void {
        WatchUi.requestUpdate();
    }

    function refreshSeconds() as Number {
        var minutes = Application.Properties.getValue("refreshMinutes");
        if (!(minutes instanceof Number) || minutes < 5) {
            minutes = DEFAULT_REFRESH_MINUTES;
        }
        return (minutes as Number) * 60;
    }

    function ensureSchedule() as Void {
        var seconds = refreshSeconds();
        var registered = Background.getTemporalEventRegisteredTime();
        if (registered == null || !(registered instanceof Time.Duration)
            || (registered as Time.Duration).value() != seconds) {
            Background.registerForTemporalEvent(new Time.Duration(seconds));
        }
    }
}
