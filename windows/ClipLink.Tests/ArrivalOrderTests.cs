using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.Tests;

public class ArrivalOrderTests
{
    private static (ArrivalOrder Order, List<byte> Got) Make()
    {
        var got = new List<byte>();
        return (new ArrivalOrder(packet => got.Add(packet[0])), got);
    }

    [Fact]
    public void Writes_whose_reads_finish_backwards_go_out_in_arrival_order()
    {
        var (order, got) = Make();
        var tickets = Enumerable.Range(0, 20).Select(_ => order.Take()).ToList();

        foreach (long ticket in Enumerable.Reverse(tickets)) order.Done(ticket, [(byte)ticket]);

        Assert.Equal(Enumerable.Range(0, 20).Select(i => (byte)i), got);
    }

    [Fact]
    public void A_failed_write_is_skipped_and_holds_nothing_back()
    {
        var (order, got) = Make();
        long a = order.Take(), b = order.Take(), c = order.Take();

        order.Done(c, [3]);
        order.Done(a, [1]);
        Assert.Equal([1], got);
        order.Done(b, null);

        Assert.Equal([1, 3], got);
    }

    [Fact]
    public void A_write_that_never_finishes_is_given_up_after_max_waiting()
    {
        var (order, got) = Make();
        order.Take(); // never done
        for (int i = 1; i <= ArrivalOrder.MaxWaiting; i++) order.Done(order.Take(), [(byte)i]);
        Assert.Empty(got);

        order.Done(order.Take(), [(byte)(ArrivalOrder.MaxWaiting + 1)]);

        Assert.Equal(Enumerable.Range(1, ArrivalOrder.MaxWaiting + 1).Select(i => (byte)i), got);
        order.Done(0, [99]); // too late: dropped
        Assert.DoesNotContain((byte)99, got);
    }
}
