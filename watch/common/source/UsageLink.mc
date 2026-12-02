import Toybox.Lang;

//! The face and the Sumbul Refresh app can't share storage. The refresh app publishes the latest
//! snapshot as the value of a private complication; the face subscribes to it.
//! Value format: "v1,<updated>,<session pct>,<session reset>,<weekly pct>,<weekly reset>"
//! (epoch seconds; "-" for an unknown reset).
module UsageLink {
    const LONG_LABEL = "SUMBUL USAGE";
    const COMPLICATION_ID = 0;

    function encode(data as Dictionary) as String? {
        if (data["ok"] != true || !(data["updated"] instanceof Number)) {
            return null;
        }
        return "v1," + data["updated"] + "," + win(data["session"]) + "," + win(data["weekly"]);
    }

    //! Back to the relay's snapshot shape, or null if the value isn't ours.
    function decode(value) as Dictionary? {
        if (!(value instanceof String)) {
            return null;
        }
        var parts = split(value as String);
        if (parts.size() != 6 || !parts[0].equals("v1")) {
            return null;
        }
        var updated = parts[1].toNumber();
        if (updated == null) {
            return null;
        }
        return {
            "ok" => true,
            "updated" => updated,
            "session" => {"pct" => num(parts[2]), "reset" => parts[3].toNumber()},
            "weekly" => {"pct" => num(parts[4]), "reset" => parts[5].toNumber()}
        };
    }

    function win(w) as String {
        if (!(w instanceof Dictionary)) {
            return "0,-";
        }
        var d = w as Dictionary;
        var pct = d["pct"] instanceof Number || d["pct"] instanceof Float ? d["pct"].toNumber() : 0;
        var reset = d["reset"] instanceof Number ? d["reset"].toString() : "-";
        return pct + "," + reset;
    }

    function num(s as String) as Number {
        var n = s.toNumber();
        return n == null ? 0 : n;
    }

    function split(s as String) as Array<String> {
        var out = [] as Array<String>;
        var rest = s;
        var i = rest.find(",");
        while (i != null) {
            out.add(rest.substring(0, i) as String);
            rest = rest.substring(i + 1, rest.length()) as String;
            i = rest.find(",");
        }
        out.add(rest);
        return out;
    }
}
