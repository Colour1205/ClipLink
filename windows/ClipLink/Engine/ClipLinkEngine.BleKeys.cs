using ClipboardDaemon.Ble;
using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Engine;

// Moves BLE keys over proven sessions, TCP or BLE (docs/ble-wire.md, section
// 3): sends this PC's newest key until the peer acks it, stores and acks the
// peer's, and makes a new key when a peer is removed or blocked. Only with a
// peer whose handshake named "ble", and only when this engine names it too.
public sealed partial class ClipLinkEngine
{
    // Set once by Start.
    private BleKeyStore bleKeyStore = null!;

    // The keys the fallback dials with: the store's, or a test's.
    private IBleKeys BleKeys => options.BleKeys ?? (IBleKeys?)bleKeyStore ?? NoBleKeys.Instance;

    private bool SpeaksBleKeys(PeerConnection conn) =>
        HandshakeMessage.Has(options.Caps, HandshakeMessage.BleCap) && HandshakeMessage.Has(conn.PeerCaps, HandshakeMessage.BleCap);

    // A session with the peer proved itself (off its read loop).
    private void BleKeysProven(PeerConnection conn)
    {
        if (!trustStore.IsTrusted(conn.PeerDeviceId)) return;
        bool speaks = SpeaksBleKeys(conn);
        bleKeyStore.NoteCap(conn.PeerDeviceId, speaks);
        if (speaks && bleKeyStore.NeedsSend(conn.PeerDeviceId)) SendNewestBleKey(conn);
    }

    // A ble_key or ble_key_ack from the peer. False for any other type.
    private bool HandleBleKeyEnvelope(Envelope envelope, PeerConnection conn)
    {
        if (envelope.Type is not (BleKeyMessage.KeyType or BleKeyMessage.AckType)) return false;
        string peer = conn.PeerDeviceId;
        if (!SpeaksBleKeys(conn) || !trustStore.IsTrusted(peer)) return true;
        if (envelope.Type == BleKeyMessage.KeyType)
        {
            if (BleKeyMessage.ParseKey(envelope.Payload) is not { } key) return true;
            bleKeyStore.Accept(peer, key.Bytes, key.Gen);
            SendEnvelope(conn, BleKeyMessage.AckType, Wire.Envelope(BleKeyMessage.AckType, BleKeyMessage.SerializeAck(key.Gen)));
        }
        else if (BleKeyMessage.ParseAck(envelope.Payload) is { } gen)
        {
            bleKeyStore.Acked(peer, gen);
        }
        WakeBle();
        return true;
    }

    // The peer was unpaired or blocked: its keys go, and the peers still
    // linked get this PC's new key.
    private void BleKeysPeerRemoved(string peer)
    {
        bleKeyStore.PeerRemoved(peer);
        foreach (var conn in connectionsByDeviceId.Values.Where(conn => conn.PeerDeviceId != peer && conn.IsSessionProven && SpeaksBleKeys(conn)).ToList())
        {
            SendNewestBleKey(conn);
        }
    }

    private void SendNewestBleKey(PeerConnection conn)
    {
        var (key, gen) = bleKeyStore.Newest;
        SendEnvelope(conn, BleKeyMessage.KeyType, Wire.Envelope(BleKeyMessage.KeyType, BleKeyMessage.SerializeKey(key, gen)));
    }
}
