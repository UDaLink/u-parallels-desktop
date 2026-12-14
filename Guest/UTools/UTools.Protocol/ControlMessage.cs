// SPDX-License-Identifier: Apache-2.0

using System.Text.Json;
using System.Text.Json.Serialization;

namespace UTools.Protocol;

/// <summary>
/// One control message. A single flexible envelope keeps the wire format small
/// and lets both sides ignore fields they do not know yet.
/// </summary>
public sealed class ControlMessage
{
    [JsonPropertyName("op")]
    public string Op { get; set; } = "";

    /// <summary>Protocol version, carried by <see cref="ControlOps.Hello"/>.</summary>
    [JsonPropertyName("v")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? Version { get; set; }

    /// <summary>U Tools version reported by the guest.</summary>
    [JsonPropertyName("tools")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? Tools { get; set; }

    /// <summary>True when the virtio-gpu driver is bound inside the guest.</summary>
    [JsonPropertyName("gpu")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? Gpu { get; set; }

    /// <summary>True when the virtio-gpu driver is staged and waiting for the
    /// device to appear on the next boot.</summary>
    [JsonPropertyName("staged")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? Staged { get; set; }

    /// <summary>True when the U: volume is mounted inside the guest.</summary>
    [JsonPropertyName("share")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? Share { get; set; }

    /// <summary>Clipboard payload format. Only <c>text</c> exists in v1.</summary>
    [JsonPropertyName("format")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? Format { get; set; }

    [JsonPropertyName("text")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? Text { get; set; }

    /// <summary>Free-form detail for <see cref="ControlOps.Log"/>.</summary>
    [JsonPropertyName("message")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? Message { get; set; }
}

public static class ControlOps
{
    public const string Hello = "hello";
    public const string Clip = "clip";
    public const string Ping = "ping";
    public const string Pong = "pong";
    public const string Log = "log";

    public const int ProtocolVersion = 1;
}

public static class ControlCodec
{
    private static readonly JsonSerializerOptions Options = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        WriteIndented = false,
    };

    public static byte[] Encode(ControlMessage message) => JsonSerializer.SerializeToUtf8Bytes(message, Options);

    public static ControlMessage? Decode(ReadOnlySpan<byte> payload)
    {
        try
        {
            return JsonSerializer.Deserialize<ControlMessage>(payload, Options);
        }
        catch (JsonException)
        {
            return null;
        }
    }
}