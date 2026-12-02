import Toybox.Application.Storage;
import Toybox.Complications;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//! Hold the mascot to open Sumbul Refresh. Also listens to the refresh app's private complication
//! and takes its snapshot when it is newer than what the face has.
class FaceDelegate extends WatchUi.WatchFaceDelegate {
    private var _linkId as Complications.Id?;

    function initialize() {
        WatchFaceDelegate.initialize();
        if (!(Toybox has :Complications)) {
            return;
        }
        _linkId = findLink();
        if (_linkId != null) {
            Complications.registerComplicationChangeCallback(method(:onComplicationChanged));
            Complications.subscribeToUpdates(_linkId as Complications.Id);
            ingest(_linkId as Complications.Id);
        }
    }

    //! Long press on the watch face. Only the mascot area opens the refresh app.
    function onPress(evt as WatchUi.ClickEvent) as Boolean {
        if (_linkId == null || !onMascot(evt.getCoordinates())) {
            return false;
        }
        try {
            Complications.exitTo(_linkId as Complications.Id);
            return true;
        } catch (e) {
            return false;
        }
    }

    function onComplicationChanged(id as Complications.Id) as Void {
        if (_linkId != null && id.equals(_linkId)) {
            ingest(id);
        }
    }

    private function ingest(id as Complications.Id) as Void {
        try {
            var data = UsageLink.decode(Complications.getComplication(id).value);
            if (data == null) {
                return;
            }
            var cur = UsageStore.usage();
            if (cur == null || !(cur["updated"] instanceof Number)
                || (data["updated"] as Number) > (cur["updated"] as Number)) {
                UsageStore.save(data);
                WatchUi.requestUpdate();
            }
        } catch (e) {
            // refresh app uninstalled
        }
    }

    private function findLink() as Complications.Id? {
        var it = Complications.getComplications();
        var c = it.next();
        while (c != null) {
            if (UsageLink.LONG_LABEL.equals(c.longLabel)) {
                return c.complicationId;
            }
            c = it.next();
        }
        return null;
    }

    //! Same geometry as FaceView's header, with a generous margin for a finger.
    private function onMascot(xy as [Number, Number]) as Boolean {
        var s = System.getDeviceSettings();
        var w = s.screenWidth;
        var scale = w / 65;
        var top = s.screenHeight * 9 / 100;
        var half = 6 * scale + 24;
        return xy[0] >= w / 2 - half && xy[0] <= w / 2 + half && xy[1] <= top + 8 * scale + 24;
    }
}
