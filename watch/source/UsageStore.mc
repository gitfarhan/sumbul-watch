import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Time;

//! Persists the last good snapshot plus the last error, and formats values for display.
(:glance)
module UsageStore {

    //! Keep the last good data when a fetch fails, so the watch still shows something.
    function save(data as Dictionary) as Void {
        if (data["ok"] == true) {
            Storage.setValue("usage", data as Dictionary<String, Application.PropertyValueType>);
            Storage.setValue("err", null);
        } else {
            Storage.setValue("err", data["err"] as String?);
        }
    }

    function usage() as Dictionary? {
        return Storage.getValue("usage") as Dictionary?;
    }

    function error() as String? {
        return Storage.getValue("err") as String?;
    }

    //! Window dictionary {"pct"=>Number,"reset"=>Number} or null.
    function window(name as String) as Dictionary? {
        var u = usage();
        if (u == null) {
            return null;
        }
        return u[name] as Dictionary?;
    }

    function pct(w as Dictionary?) as Number {
        if (w == null || w["pct"] == null) {
            return 0;
        }
        return (w["pct"] as Number).toNumber();
    }

    //! "1h 20m", "3d 4h", "12m" until the reset time; "-" if unknown or past.
    function untilReset(w as Dictionary?) as String {
        if (w == null || w["reset"] == null) {
            return "-";
        }
        var secs = (w["reset"] as Number) - Time.now().value();
        if (secs <= 0) {
            return "reset";
        }
        var mins = secs / 60;
        if (mins < 60) {
            return mins + "m";
        }
        var hours = mins / 60;
        if (hours < 24) {
            return hours + "h " + (mins % 60) + "m";
        }
        return (hours / 24) + "d " + (hours % 24) + "h";
    }

    //! "now", "7m ago", "2h ago" since the relay fetched the data.
    function age() as String {
        var u = usage();
        if (u == null || u["updated"] == null) {
            return "";
        }
        var mins = (Time.now().value() - (u["updated"] as Number)) / 60;
        if (mins < 1) {
            return "now";
        }
        if (mins < 60) {
            return mins + "m ago";
        }
        return (mins / 60) + "h ago";
    }

    //! Short human message for an error code, or null when there is nothing to report.
    function errorText() as String? {
        var e = error();
        if (e == null) {
            return null;
        }
        if (e.equals("setup")) {
            return "Set relay in Garmin Connect";
        }
        if (e.equals("key")) {
            return "Wrong relay key";
        }
        if (e.equals("login")) {
            return "Log in to Claude on relay";
        }
        if (e.equals("pending")) {
            return "Relay has no data yet";
        }
        if (e.equals("https")) {
            return "Relay must use HTTPS";
        }
        if (e.equals("phone")) {
            return "Phone not connected";
        }
        return "Failed: " + e;
    }
}
