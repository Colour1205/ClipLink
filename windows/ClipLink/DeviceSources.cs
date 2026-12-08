namespace ClipLink;

// Which devices the Synced page can be narrowed to (the sidebar's device rows),
// and the list narrowed to one of them. The HarmonyOS app's
// synced/DeviceSources.ets, in C#. Plain C# on purpose (no WinUI), so
// ClipLink.Tests can link this file in and run it.
//
// The order never depends on anything that changes on its own (connection
// state, the last beacon, arrival order): a device coming online or going
// away never makes the rows jump.
internal static class DeviceSources
{
    // The filter id that means "every device".
    public const string AllDevices = "";

    // A device this PC knows of, for the order of the list: whether it is
    // paired here, and the name it proved it has (the trust store's, never a
    // beacon's, which may change or claim anything).
    internal sealed record Known(string Id, string? Name, bool Trusted);

    // The ids to pick from, in order: All, then this device when it made any
    // of the items, then every other device that made one or is paired here
    // (paired before unpaired, then by name, named before unnamed, then by
    // id). A device that is neither paired nor in the list is left out, and
    // so is this device when it made nothing.
    public static List<string> Of(IEnumerable<string> itemDeviceIds, string ownId, IEnumerable<Known> known)
    {
        var withItems = new HashSet<string>(itemDeviceIds, StringComparer.Ordinal);
        var peers = new Dictionary<string, Known>(StringComparer.Ordinal);
        foreach (var device in known)
        {
            if (device.Id == ownId || device.Id == AllDevices) continue;
            if (!device.Trusted && !withItems.Contains(device.Id)) continue;
            // A paired record wins over an unpaired one for the same key.
            if (!peers.TryGetValue(device.Id, out var seen) || (!seen.Trusted && device.Trusted)) peers[device.Id] = device;
        }
        foreach (string id in withItems)
        {
            if (id == ownId || id == AllDevices || peers.ContainsKey(id)) continue;
            peers[id] = new Known(id, null, false);
        }
        var sources = new List<string> { AllDevices };
        if (ownId != AllDevices && withItems.Contains(ownId)) sources.Add(ownId);
        var ordered = peers.Values.ToList();
        ordered.Sort(Compare);
        sources.AddRange(ordered.Select(device => device.Id));
        return sources;
    }

    private static int Compare(Known a, Known b)
    {
        if (a.Trusted != b.Trusted) return a.Trusted ? -1 : 1;
        if (a.Name != null && b.Name == null) return -1;
        if (a.Name == null && b.Name != null) return 1;
        if (a.Name != null && b.Name != null)
        {
            int byName = string.CompareOrdinal(a.Name.ToLowerInvariant(), b.Name.ToLowerInvariant());
            if (byName != 0) return byName;
        }
        return string.CompareOrdinal(a.Id, b.Id);
    }

    // Whether there is anything to choose: two devices or more besides All.
    // With one device, All and that device would show the same list.
    public static bool OffersChoice(IReadOnlyList<string> sources) => sources.Count(id => id != AllDevices) >= 2;

    // The filter in effect: the one picked while its device is still a
    // source, else All (the device was unpaired, or its last item went).
    public static string Resolve(string filterId, IReadOnlyList<string> sources) =>
        filterId != AllDevices && sources.Contains(filterId) ? filterId : AllDevices;

    // The items one device made, in their order. All gives the list itself.
    public static IReadOnlyList<T> Filter<T>(IReadOnlyList<T> items, Func<T, string> deviceOf, string filterId) =>
        filterId == AllDevices ? items : items.Where(item => deviceOf(item) == filterId).ToList();
}
