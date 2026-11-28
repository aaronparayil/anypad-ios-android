// Which USB Bluetooth adapters can be handed to WSL, worked out from `usbipd list` lines.
//
// Intel is the one tested. Realtek, Broadcom, Qualcomm and CSR have drivers in WSL's kernel;
// Realtek, Broadcom and Qualcomm need their firmware loaded again inside WSL, which in_wsl.sh
// does. MediaTek can't work: WSL's kernel is built without btusb's MediaTek support.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;

class Adapter
{
    public string BusId, Vid, Pid, Name, Line;
    public string Make;     // intel realtek broadcom qualcomm csr mediatek other

    public bool Supported { get { return Make != "mediatek"; } }
    public bool Tested { get { return Make == "intel"; } }
    public bool Attached { get { return Line.IndexOf("Attached", StringComparison.OrdinalIgnoreCase) >= 0; } }

    public string Shown
    {
        get
        {
            switch (Make)
            {
                case "intel": return "Intel";
                case "realtek": return "Realtek";
                case "broadcom": return "Broadcom";
                case "qualcomm": return "Qualcomm";
                case "csr": return "CSR";
                case "mediatek": return "MediaTek";
                default: return "Bluetooth";
            }
        }
    }

    // What the Windows window and messages say about it.
    public string Describe()
    {
        if (!Supported) return Shown + " adapter: doesn't work in WSL (its kernel has no MediaTek driver)";
        return Shown + " adapter" + (Tested ? "" : " (untested; should work)");
    }
}

static class Adapters
{
    // "1-14   8087:0033  Intel(R) Wireless Bluetooth(R)        Not shared"
    static readonly Regex Row = new Regex(@"^\s*(\d+-\d+)\s+([0-9A-Fa-f]{4}):([0-9A-Fa-f]{4})\s+(.+?)\s{2,}(\S.*?)\s*$");

    public static Adapter Parse(string line)
    {
        var m = Row.Match(line ?? "");
        if (!m.Success) return null;
        string name = m.Groups[4].Value.Trim();
        if (name.IndexOf("bluetooth", StringComparison.OrdinalIgnoreCase) < 0) return null;
        string vid = m.Groups[2].Value.ToLowerInvariant();
        return new Adapter { BusId = m.Groups[1].Value, Vid = vid, Pid = m.Groups[3].Value.ToLowerInvariant(), Name = name, Line = line, Make = MakeOf(vid, name) };
    }

    // The driver's name in Windows says who made the chip; many adapters carry another
    // company's USB vendor ID, so the name comes first.
    public static string MakeOf(string vid, string name)
    {
        string n = name.ToLowerInvariant();
        if (n.Contains("mediatek") || Regex.IsMatch(n, @"\bmtk")) return "mediatek";
        if (n.Contains("realtek")) return "realtek";
        if (n.Contains("intel")) return "intel";
        if (n.Contains("qualcomm") || n.Contains("atheros")) return "qualcomm";
        if (n.Contains("broadcom")) return "broadcom";
        if (n.Contains("cambridge silicon") || Regex.IsMatch(n, @"\bcsr")) return "csr";
        switch (vid)
        {
            case "8087": return "intel";
            case "0bda": return "realtek";
            case "0e8d": return "mediatek";
            case "0cf3": return "qualcomm";
            case "0a5c": return "broadcom";
            case "0a12": return "csr";
            default: return "other";
        }
    }

    public static List<Adapter> Find(IEnumerable<string> lines)
    {
        return lines.Select(Parse).Where(a => a != null).ToList();
    }

    // The one to use: the only supported adapter, or the only one whose make is known.
    // Null when there is none, or more than one to choose from.
    public static Adapter Pick(List<Adapter> all)
    {
        var ok = all.Where(a => a.Supported).ToList();
        if (ok.Count == 1) return ok[0];
        var known = ok.Where(a => a.Make != "other").ToList();
        return known.Count == 1 ? known[0] : null;
    }

    // Why Pick found nothing, in words.
    public static string WhyNone(List<Adapter> all)
    {
        if (all.Count == 0) return "No USB Bluetooth adapter found";
        if (all.All(a => !a.Supported)) return all[0].Describe();
        return "More than one Bluetooth adapter: unplug one, or choose one with controller.exe --busid";
    }
}
