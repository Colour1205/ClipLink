namespace ClipboardDaemon.Engine;

// What to do with the device that answered a dial this PC made on its own -
// the beacon dial or the off-LAN reconnect loop, both toward one trusted
// device (ClipLinkEngine.ConnectToPeer). Apart from the engine so the rule can
// be tested without one.
//
// Only a device this PC already trusts is kept. Anything else is dropped
// quietly: DHCP may have handed the trusted device's old address to a new
// device, and it never asked to pair, so it gets no pairing request. Pairing
// is only ever started by the user (PairByAddress) or by the other device
// dialling in. The same rule is in every platform's engine: change them together.
internal enum AutoDialAnswer
{
    // The device that was dialled.
    Expected,
    // Another device this PC trusts, now at that address: kept as that device.
    OtherTrustedDevice,
    // Not trusted: closed with no pairing request.
    Drop,
}

internal static class AutoDialAnswers
{
    // answeredTrusted: in the trust store before this connection, so a
    // passphrase proof in an unasked-for answer doesn't count.
    public static AutoDialAnswer Classify(string expectedId, string answeredId, bool answeredTrusted)
    {
        if (!answeredTrusted) return AutoDialAnswer.Drop;
        return answeredId == expectedId ? AutoDialAnswer.Expected : AutoDialAnswer.OtherTrustedDevice;
    }
}
