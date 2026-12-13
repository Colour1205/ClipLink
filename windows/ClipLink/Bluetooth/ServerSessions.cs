using Windows.Devices.Bluetooth.GenericAttributeProfile;

namespace ClipLink.Bluetooth;

// WinGattServer's centrals, one WinServerLink per device. A central that
// redials at once can bring its new GattSession before the old one's Closed
// has come, so a link (or a session let go of) belongs to the session that
// made it: one from a session that is closed by now gives way to the new
// one. The same session can come as a different object, so sessions are
// told apart by reference only when the older one has closed. Thread-safe.
internal sealed class ServerSessions
{
    private readonly object gate = new();
    private readonly Dictionary<string, WinServerLink> links = new();
    // Sessions this side let go of: ignored until they close.
    private readonly Dictionary<string, GattSession> ignored = new();
    // The session whose events are watched, per device.
    private readonly Dictionary<string, GattSession> watched = new();

    // The session's link and false, or a new one from make (null: none) and
    // true; null and false for a session let go of. stale: the closed
    // session's link it replaced, for the caller to drop.
    public (WinServerLink? Link, bool Made, WinServerLink? Stale) LinkFor(GattSession session, Func<WinServerLink?> make)
    {
        string id = session.DeviceId.Id;
        lock (gate)
        {
            if (ignored.TryGetValue(id, out var letGo))
            {
                if (!IsClosed(letGo) || ReferenceEquals(letGo, session)) return (null, false, null);
                ignored.Remove(id);
            }
            WinServerLink? stale = null;
            if (links.TryGetValue(id, out var known))
            {
                if (ReferenceEquals(known.Session, session) || !IsClosed(known.Session)) return (known, false, null);
                stale = known;
                links.Remove(id);
            }
            var link = make();
            if (link != null) links[id] = link;
            return (link, link != null, stale);
        }
    }

    // Whether session's events still need watching (once per session).
    public bool Watch(GattSession session)
    {
        string id = session.DeviceId.Id;
        lock (gate)
        {
            if (watched.TryGetValue(id, out var known) && (ReferenceEquals(known, session) || !IsClosed(known))) return false;
            watched[id] = session;
            return true;
        }
    }

    // link ended; let go of its session (sessionGone false) until it closes.
    public void Ended(WinServerLink link, bool sessionGone)
    {
        string id = link.Session.DeviceId.Id;
        lock (gate)
        {
            if (links.TryGetValue(id, out var known) && known == link) links.Remove(id);
            if (!sessionGone) ignored[id] = link.Session;
        }
    }

    // session closed: its link, if it still holds the device's place.
    public WinServerLink? Closed(GattSession session)
    {
        string id = session.DeviceId.Id;
        lock (gate)
        {
            if (ignored.TryGetValue(id, out var letGo) && Same(letGo, session)) ignored.Remove(id);
            if (watched.TryGetValue(id, out var seen) && Same(seen, session)) watched.Remove(id);
            return links.TryGetValue(id, out var link) && Same(link.Session, session) ? link : null;
        }
    }

    public List<WinServerLink> Links()
    {
        lock (gate) return links.Values.ToList();
    }

    // known is the closed session (the same object, or closed itself).
    private static bool Same(GattSession known, GattSession closed) => ReferenceEquals(known, closed) || IsClosed(known);

    private static bool IsClosed(GattSession session)
    {
        try
        {
            return session.SessionStatus == GattSessionStatus.Closed;
        }
        catch (Exception)
        {
            return true;
        }
    }
}
