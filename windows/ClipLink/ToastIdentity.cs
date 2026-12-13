using System.Security.Cryptography;
using System.Text;

namespace ClipLink;

// The notification identity (AppUserModelID) the toast library gives this exe:
// the SHA-1 of its path, in hex. Windows files its notification settings
// under it too.
internal static class ToastIdentity
{
    public static string AumidOf(string exe) => Convert.ToHexString(SHA1.HashData(Encoding.UTF8.GetBytes(exe)));
}
