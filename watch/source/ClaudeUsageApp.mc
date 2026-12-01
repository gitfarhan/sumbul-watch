import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

//! Background refresh interval. Garmin's minimum is 5 minutes.
const REFRESH_SECONDS = 15 * 60;

(:background)
class ClaudeUsageApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        ensureSchedule();
        return [new FaceView()];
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

    function ensureSchedule() as Void {
        var registered = Background.getTemporalEventRegisteredTime();
        if (registered == null || !(registered instanceof Time.Duration)
            || (registered as Time.Duration).value() != REFRESH_SECONDS) {
            Background.registerForTemporalEvent(new Time.Duration(REFRESH_SECONDS));
        }
    }
}
