// SPDX-License-Identifier: Apache-2.0

using System.Collections.Concurrent;

namespace UTools.Agent;

/// <summary>
/// Runs clipboard calls on a dedicated single-threaded-apartment thread.
/// <see cref="System.Windows.Forms.Clipboard.SetText(string)"/> refuses to run on
/// the MTA threads the channel reader uses ("must be set to single thread
/// apartment (STA) mode before OLE calls"), and the watcher's window thread is
/// busy pumping messages, so clipboard work gets a thread of its own.
/// </summary>
internal static class StaClipboard
{
    private static readonly BlockingCollection<Action> Queue = new();
    private static readonly Thread Worker;

    static StaClipboard()
    {
        Worker = new Thread(Pump)
        {
            IsBackground = true,
            Name = "utools-clipboard",
        };
        Worker.SetApartmentState(ApartmentState.STA);
        Worker.Start();
    }

    /// <summary>Writes <paramref name="text"/> to the clipboard, ignoring failures.</summary>
    public static void Set(string text)
    {
        Run(() => System.Windows.Forms.Clipboard.SetText(text));
    }

    /// <summary>Reads clipboard text, returning an empty string when unavailable.</summary>
    public static string Get()
    {
        var result = "";
        Run(() =>
        {
            if (System.Windows.Forms.Clipboard.ContainsText())
            {
                result = System.Windows.Forms.Clipboard.GetText();
            }
        });
        return result;
    }

    private static void Run(Action action)
    {
        using var done = new ManualResetEventSlim(false);
        Exception? failure = null;
        Queue.Add(() =>
        {
            try
            {
                action();
            }
            catch (Exception error)
            {
                failure = error;
            }
            finally
            {
                done.Set();
            }
        });

        if (!done.Wait(TimeSpan.FromSeconds(2)))
        {
            Program.Log("剪贴板线程超时");
            return;
        }

        if (failure is not null)
        {
            Program.Log($"剪贴板操作失败：{failure.Message}");
        }
    }

    private static void Pump()
    {
        foreach (var action in Queue.GetConsumingEnumerable())
        {
            action();
        }
    }
}