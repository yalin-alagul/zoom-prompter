using System.Net.WebSockets;
using System.Text.Json.Nodes;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Vosk;

namespace ZoomPrompter;

internal static class Speech
{
    public static Model LoadModel()
    {
        Vosk.Vosk.SetLogLevel(-1);
        return new Model(Path.Combine(AppContext.BaseDirectory, "vosk-model-small-en-us-0.15"));
    }

    public static IWaveProvider ConvertAudio(IWaveProvider source)
    {
        ISampleProvider samples = source.ToSampleProvider();
        if (samples.WaveFormat.Channels > 1)
        {
            var stereo = new MultiplexingSampleProvider([samples], 2);
            stereo.ConnectInputToOutput(0, 0);
            stereo.ConnectInputToOutput(1, 1);
            samples = stereo.ToMono();
        }
        return new SampleToWaveProvider16(new WdlResamplingSampleProvider(samples, 16000));
    }

    static async Task Receive(ClientWebSocket socket, Action<string, bool> report, CancellationToken token)
    {
        var buffer = new byte[16384];
        while (!token.IsCancellationRequested)
        {
            using var message = new MemoryStream();
            WebSocketReceiveResult part;
            do
            {
                part = await socket.ReceiveAsync(new ArraySegment<byte>(buffer), token);
                if (part.MessageType == WebSocketMessageType.Close)
                    throw new IOException("Deepgram disconnected. " + part.CloseStatusDescription);
                message.Write(buffer, 0, part.Count);
            } while (!part.EndOfMessage);
            var data = JsonNode.Parse(message.ToArray())!;
            if ((string?)data["type"] == "Error") throw new IOException(data["description"]?.ToString());
            if ((string?)data["type"] != "Results") continue;
            var text = (string?)data["channel"]?["alternatives"]?[0]?["transcript"] ?? "";
            if (text.Length > 0) report(text, (bool?)data["is_final"] == true);
        }
    }

    public static async Task Listen(bool cloud, string secret, string hints, Action ready,
        Action<string, bool> report, CancellationToken token)
    {
        using var model = cloud ? null : LoadModel();
        using var recognizer = model == null ? null : new VoskRecognizer(model, 16000);
        using var socket = cloud ? new ClientWebSocket() : null;
        if (socket != null)
        {
            var key = Preferences.Reveal(secret);
            if (key.Length == 0) throw new InvalidOperationException("Add a Deepgram key in Settings.");
            socket.Options.SetRequestHeader("Authorization", "Token " + key);
            string terms = string.Concat(hints.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries)
                .Distinct().Take(20).Select(h => "&keyterm=" + Uri.EscapeDataString(h[..Math.Min(60, h.Length)])));
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
            timeout.CancelAfter(TimeSpan.FromSeconds(15));
            await socket.ConnectAsync(new Uri("wss://api.deepgram.com/v1/listen?model=nova-3&language=en-US&encoding=linear16&sample_rate=16000&channels=1&interim_results=true&smart_format=true&endpointing=300" + terms), timeout.Token);
        }

        token.ThrowIfCancellationRequested();
        using var capture = new WasapiLoopbackCapture();
        var buffer = new BufferedWaveProvider(capture.WaveFormat) { BufferDuration = TimeSpan.FromSeconds(5), ReadFully = true };
        var pcm = ConvertAudio(buffer);
        var failure = new TaskCompletionSource<Exception>(TaskCreationOptions.RunContinuationsAsynchronously);
        capture.DataAvailable += (_, e) =>
        {
            try { buffer.AddSamples(e.Buffer, 0, e.BytesRecorded); }
            catch (Exception error) { failure.TrySetResult(error); }
        };
        capture.RecordingStopped += (_, e) => failure.TrySetResult(e.Exception ?? new IOException("Audio playback device stopped."));
        capture.StartRecording();
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(token);
        var receive = socket == null ? null : Receive(socket, report, lifetime.Token);
        try
        {
            ready();
            var frame = new byte[3200];
            using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(100));
            while (await timer.WaitForNextTickAsync(token))
            {
                if (failure.Task.IsCompleted) throw await failure.Task;
                if (receive?.IsCompleted == true) await receive;
                // WASAPI stops producing packets during silence. Pad quiet periods so
                // recognition can finalize the previous phrase without another speaker.
                do
                {
                    int count = pcm.Read(frame, 0, frame.Length);
                    if (socket != null)
                        await socket.SendAsync(frame.AsMemory(0, count), WebSocketMessageType.Binary, true, token);
                    else
                    {
                        bool final = recognizer!.AcceptWaveform(frame, count);
                        var data = JsonNode.Parse(final ? recognizer.Result() : recognizer.PartialResult());
                        report((string?)data?[final ? "text" : "partial"] ?? "", final);
                    }
                } while (buffer.BufferedDuration.TotalMilliseconds >= 150 && !token.IsCancellationRequested);
            }
        }
        finally
        {
            lifetime.Cancel();
            capture.StopRecording();
            if (receive != null)
            {
                try { await receive; } catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
            }
        }
    }
}
