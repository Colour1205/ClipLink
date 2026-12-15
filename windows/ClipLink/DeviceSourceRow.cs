using System.Collections.ObjectModel;
using ClipboardDaemon.Engine;

namespace ClipLink;

// One device row in the navigation pane (under Synced and Devices): selecting
// it shows Synced narrowed to that device. Kept and updated while the device
// stays a source, so its row keeps its place and selection.
public sealed class DeviceSourceRow : Observable
{
    public DeviceSourceRow(string id, string label, bool isThisPC, bool online)
    {
        Id = id;
        this.label = label;
        IsThisPC = isThisPC;
        this.online = online;
    }

    public string Id { get; }
    public bool IsThisPC { get; }

    private string label;
    public string Label => label;

    private bool online;
    // Connected now (never for this PC, which has no dot).
    public bool Online => online;

    public string AutomationName => IsThisPC ? label : $"{label}, {(online ? "connected" : "not connected")}";

    public void Update(string newLabel, bool newOnline)
    {
        if (newLabel == label && newOnline == online) return;
        label = newLabel;
        online = newOnline;
        Raise(nameof(Label), nameof(Online), nameof(AutomationName));
    }
}

// The navigation pane's device rows, worked out from the history and the
// devices the way DeviceSources orders them.
internal static class DeviceSourceRows
{
    public const string ThisPCLabel = "This PC";

    // Brings `rows` in line with what the history and the device lists say
    // now; returns the source ids (All first) for the filter to be checked against.
    public static List<string> Sync(ObservableCollection<DeviceSourceRow> rows, IReadOnlyList<HistoryItem> items, string ownId,
        IReadOnlyCollection<DeviceRow> paired, IEnumerable<DeviceRow> others)
    {
        var known = paired.Select(row => new DeviceSources.Known(row.PublicKey, row.Listing.Name, true))
            .Concat(others.Select(row => new DeviceSources.Known(row.PublicKey, null, false)));
        var sources = DeviceSources.Of(items.Select(item => DeviceOf(item, ownId)), ownId, known);
        var byId = paired.ToDictionary(row => row.PublicKey, StringComparer.Ordinal);
        var itemNames = new Dictionary<string, string?>(StringComparer.Ordinal);
        foreach (var item in items) itemNames.TryAdd(item.DeviceId, item.DeviceName);

        var wanted = sources.Where(id => id != DeviceSources.AllDevices).Select(id =>
        {
            if (id == ownId) return (Id: id, Label: ThisPCLabel, Online: false);
            if (byId.TryGetValue(id, out var row)) return (Id: id, Label: row.Title, Online: row.Connected);
            return (Id: id, Label: DeviceLabel.Of(id, itemNames.GetValueOrDefault(id)), Online: false);
        }).ToList();
        CollectionSync.ByKey(rows, wanted, row => row.Id, source => source.Id,
            source => new DeviceSourceRow(source.Id, source.Label, source.Id == ownId, source.Online),
            (row, source) => row.Update(source.Label, source.Online));
        return sources;
    }

    // The device an item came from, as DeviceSources names it.
    public static string DeviceOf(HistoryItem item, string ownId) => item.FromThisDevice ? ownId : item.DeviceId;
}
