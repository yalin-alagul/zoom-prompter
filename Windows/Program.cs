using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Vosk;

namespace ZoomPrompter;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        if (args.Contains("--self-test"))
        {
            string log = Path.Combine(AppContext.BaseDirectory, "self-test.log");
            try
            {
                Test();
                File.WriteAllText(log, "Passed: window, settings, encrypted keys, model, resampling, retrieval, prompts, streaming and summary protection.");
                return 0;
            }
            catch (Exception e) { File.WriteAllText(log, e.ToString()); return 1; }
        }
        try { Application.Run(new Panel(Preferences.Load())); return 0; }
        catch (Exception e) { MessageBox.Show(e.Message, "Zoom Prompter"); return 1; }
    }

    static void Test()
    {
        static void Check(bool value) { if (!value) throw new InvalidOperationException("Self-test assertion failed."); }
        var prefs = new Preferences();
        using var panel = new Panel(prefs, false);
        using var settings = new Settings(prefs);
        panel.Show();
        settings.Show();
        Application.DoEvents();
        Check(panel.Visible && settings.Visible);
        Check(Preferences.Reveal(Preferences.Protect("example")) == "example");
        using var model = Speech.LoadModel();
        using var speech = new VoskRecognizer(model, 16000);
        var buffer = new BufferedWaveProvider(WaveFormat.CreateIeeeFloatWaveFormat(48000, 2));
        var bytes = new byte[3200];
        Check(Speech.ConvertAudio(buffer).Read(bytes, 0, bytes.Length) == bytes.Length);
        speech.AcceptWaveform(bytes, bytes.Length);
        if (Environment.GetEnvironmentVariable("ZOOM_PROMPTER_TEST_WAV") is { } fixture)
        {
            using var wave = new WaveFileReader(fixture);
            var stereo = new WdlResamplingSampleProvider(wave.ToSampleProvider().ToStereo(), 48000);
            var converted = Speech.ConvertAudio(stereo.ToWaveProvider());
            string words = "";
            int count;
            while ((count = converted.Read(bytes, 0, bytes.Length)) > 0)
                if (speech.AcceptWaveform(bytes, count)) words += speech.Result();
            words += speech.FinalResult();
            if (!words.Contains("one zero zero zero one") || !words.Contains("three"))
                throw new InvalidDataException("Unexpected speech recognition result: " + words);
        }
        var passages = Library.Find([new("private.csv", "Line 12", "attendance increased"),
            new("other", "", "profits")], "What happened to attendance?", default);
        Check(passages.Count == 1);
        var prompt = new Prompt(new string('x', 6500), "context", passages, false, false, false);
        Check(prompt.Excerpt.Length == 6000 && !prompt.Input.Contains("private.csv") && prompt.Input.Contains("attendance"));
        Check(prompt.Instruction.Contains("interviewee") && (prompt with { Interviewer = true }).Instruction.Contains("interviewer"));
        using var local = Assistant.Request(new("http://localhost:1234", "local"), false, prompt);
        Check(local.RequestUri!.AbsolutePath == "/v1/chat/completions");
        Check(!new Provider("https://example.org", "gpt-6.2-sol").SupportsFast(false));
        static string Decode(string data, bool claude, bool compact) =>
            Assistant.Decode(new StringReader(data), false, claude, compact, _ => { }, default).GetAwaiter().GetResult();
        const string stream = "data: {\"choices\":[{\"delta\":{\"content\":\"Yes\"}}]}\n";
        Check(Decode(stream + "data: [DONE]", false, false) == "Yes");
        Check(Decode("data: {\"delta\":{\"text\":\"Notes\"}}\ndata: {\"delta\":{\"stop_reason\":\"end_turn\"}}\ndata: {\"type\":\"message_stop\"}", true, true) == "Notes");
        try { Decode(stream, false, true); throw new Exception("Accepted incomplete summary"); }
        catch (InvalidDataException) { }
    }
}
