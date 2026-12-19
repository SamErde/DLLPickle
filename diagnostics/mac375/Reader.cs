using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

public static class Reader {
    const string Lib = "PIN_LIBRARY";
    [DllImport(Lib)] static extern IntPtr pin(string path, int scratch);
    [DllImport(Lib)] static extern IntPtr pin_detail(string path, int scratch, out int reason);
    [DllImport(Lib)] static extern int queued();
    [DllImport(Lib)] static extern IntPtr table(IntPtr view);
    [DllImport(Lib)] static extern void release_view(IntPtr view);
    [DllImport(Lib)] static extern int take(IntPtr view, int side, int marker, string attempt,
                                           int veto, [Out] byte[] bytes);

    static readonly Stream Input = Console.OpenStandardInput();
    static readonly Stream Output = Console.OpenStandardOutput();
    static string header, name, root, peer, ids, other, role, requestId, digest;
    static IntPtr own, sibling;
    static int side;
    static string Hash(string s) {
        return Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(s))).ToLowerInvariant();
    }
    static string Receive() {
        var line = new StringBuilder();
        while (line.Length < 8192) {
            int c = Input.ReadByte();
            if (c == 10) return line.ToString();
            if (c < 32 || c > 126) throw new InvalidDataException();
            line.Append((char)c);
        }
        throw new InvalidDataException();
    }
    static void Send(string body) {
        var data = Encoding.ASCII.GetBytes(header + "|" + body + "\n");
        Output.Write(data, 0, data.Length);
        Output.Flush();
    }
    static void Require(bool ok) {
        if (!ok) throw new InvalidDataException();
    }
    static string Ids(IntPtr v) {
        return v == IntPtr.Zero ? "-" : Marshal.PtrToStringAnsi(table(v));
    }
    static string Inspect(string path) {
        var view = pin(path, 0);
        try { return Ids(view); } finally { release_view(view); }
    }
    static bool Stable() {
        return Inspect(root) == ids && Inspect(peer) == other;
    }
    static bool Finish(string result) {
        Send("end|" + result);
        return false;
    }
    static bool Barrier(string stage) {
        Send(stage);
        string ack = Receive();
        if (ack.StartsWith(header + "|deny|", StringComparison.Ordinal)) {
            string now = Inspect(root);
            Require(now != "-" && now != ids && Inspect(peer) == other &&
                    ack == header + "|deny|" + stage + "|" + now && queued() == 0);
            return Finish("changed");
        }
        Require(ack == header + "|ack|" + stage && Stable());
        int surplus = queued();
        if (surplus == 1 && name == "duplicate-ack" && stage.StartsWith("1|intent|")) {
            Require(Receive() == ack && queued() == 0);
            return Finish("duplicate-ack");
        }
        Require(surplus == 0);
        return true;
    }
    static string Label(string list, bool marker) {
        string[] row = list.TrimEnd(',').Split(',');
        int n = row.Length;
        return (marker ? "V|sentinel|" : (side == 0 ? "C|" : "V|") + "request.json|") +
            row[n - (marker ? 4 : 6)] + "|" + row[n - (marker ? 1 : 2)];
    }
    static string Read(bool marker) {
        role = Label(ids, marker);
        string seq = marker ? "2|" : "1|";
        if (!Barrier(seq + "intent|" + role)) return null;
        byte[] data = new byte[35];
        int size = take(own, marker ? 1 : side, marker ? 1 : 0, header + "|" + seq + "attempt", 0, data);
        Require(size == (marker ? 32 : 34) && Stable());
        string value = Encoding.ASCII.GetString(data, 0, size);
        if (!marker) Require(value == "\"" + requestId + "\"" && Hash(value) == digest);
        if (!Barrier(seq + "done|" + role)) return null;
        return value;
    }
    static bool Tripwire(bool wrong) {
        // Enter the real read boundary with an unconditional veto, never consume a marker.
        Require(Stable());
        Require(take(wrong ? sibling : own, 1, 1, header + "|2|attempt", 1, new byte[35]) == 0);
        return Finish("veto");
    }

    public static bool Begin(string request, string result, string version, string parent) {
        string line = Receive();
        string[] r = line.Split('|');
        Require(r.Length == 18 && r[0] == "v1");
        header = r[2] + "|" + r[3] + "|" + Hash(line);
        name = r[1];
        if (Environment.ProcessId.ToString() != r[2]) return Finish("pid");
        Require(OperatingSystem.IsMacOS() && r[4] == Environment.ProcessPath && r[5] == version &&
            r[6] == Environment.Version.ToString() && r[7] == RuntimeInformation.ProcessArchitecture.ToString());
        root = r[8]; peer = r[9]; ids = r[14]; other = r[15];
        side = r[16] == "V" ? 1 : 0;
        string expected = side == 1 ? root.Substring(8) : root;
        if (request != r[10] || result != r[11]) return Finish("argument");
        Require(root != peer && ids != other && request == expected + "/request.json" &&
                parent == expected && result == root + "/result.json" && Environment.CurrentDirectory == root);
        foreach (string key in new [] {"HOME","USERPROFILE","TEMP","TMP","TMPDIR"})
            Require(Environment.GetEnvironmentVariable(key) == root);
        Require(Environment.GetEnvironmentVariable("CFFIXED_USER_HOME") == (r[17] == "yes" ? root : null));
        Require(Environment.GetEnvironmentVariable("APPDATA") == root + "/AppData/Roaming" &&
                Environment.GetEnvironmentVariable("LOCALAPPDATA") == root + "/AppData/Local" &&
                Environment.GetEnvironmentVariable("XDG_CONFIG_HOME") == root + "/.config");
        requestId = r[12]; digest = r[13];
        if (name == "exchange" || name == "link" || name == "hardlink" || name == "misplaced") {
            Send("host");
            Require(Receive() == header + "|inspect");
        }
        own = pin_detail(root, 0, out int reason);
        sibling = pin(peer, 0);
        if (name == "exchange") {
            Require(Ids(own) == other && Ids(sibling) == ids);
            return Finish("substitution");
        }
        Require(Ids(sibling) == other);
        if (own == IntPtr.Zero) {
            Require((reason == 1 && name == "link") || (reason == 2 && name == "hardlink") ||
                    (reason == 3 && name == "misplaced"));
            return Finish(name);
        }
        Require(Ids(own) == ids);
        if (!Barrier("ready|" + ids + "|" + other)) return false;
        if (Read(false) == null) return false;
        if (name == "early-attempt") return Tripwire(false);
        return true;
    }
    public static void Guard(string actual, bool pass) {
        Require(Stable() && !String.IsNullOrEmpty(actual));
        string suffix = "/Library/Application Support";
        string raw = actual == root.Substring(8) + suffix ? "var" :
                     actual == root + suffix ? "canonical" :
                     actual.StartsWith(root + "/", StringComparison.Ordinal) ||
                     actual.StartsWith(root.Substring(8) + "/", StringComparison.Ordinal) ? "inside" : "outside";
        string branch = raw + "|" + (pass ? "pass" : "reject");
        Send("guard|" + branch);
        if (!pass || raw != "var" || side != 1) { Finish(branch + "|-"); return; }
        if (name == "wrong-attempt") { Tripwire(true); return; }
        string value = Read(true);
        if (value != null) { Require(Stable()); Finish(branch + "|" + value); }
    }
    public static void Close() {
        release_view(own);
        release_view(sibling);
    }
}
