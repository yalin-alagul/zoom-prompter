using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using UglyToad.PdfPig;
using UglyToad.PdfPig.DocumentLayoutAnalysis.TextExtractor;

namespace ZoomPrompter;

internal sealed class Preferences
{
    public bool Interviewer { get; set; }
    public bool Detailed { get; set; }
    public bool Automatic { get; set; }
    public bool CloudSpeech { get; set; }
    public bool Lookup { get; set; } = true;
    public string Context { get; set; } = "";
    public string Hints { get; set; } = "";
    public string Deepgram { get; set; } = "";
    public bool Claude { get; set; }
    public Provider OpenAI { get; set; } = new("https://api.openai.com/v1", "gpt-5.4-mini");
    public Provider Anthropic { get; set; } = new("https://api.anthropic.com", "claude-haiku-5-5");
    public List<string> Saved { get; set; } = [];
    public List<Passage> Library { get; set; } = [];

    public static string FileName = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ZoomPrompter", "settings.json");

    public static Preferences Load() => File.Exists(FileName)
        ? JsonSerializer.Deserialize<Preferences>(File.ReadAllBytes(FileName)) ?? throw new InvalidDataException()
        : new();

    public void Save()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(FileName)!);
        File.WriteAllBytes(FileName + ".tmp", JsonSerializer.SerializeToUtf8Bytes(this));
        File.Move(FileName + ".tmp", FileName, true);
    }

    public static string Protect(string text) => text.Length == 0 ? "" : Convert.ToBase64String(
        ProtectedData.Protect(Encoding.UTF8.GetBytes(text), null, DataProtectionScope.CurrentUser));
    public static string Reveal(string text) => text.Length == 0 ? "" : Encoding.UTF8.GetString(
        ProtectedData.Unprotect(Convert.FromBase64String(text), null, DataProtectionScope.CurrentUser));
}

internal record Provider(string Endpoint, string Model, string Secret = "", bool Fast = false)
{
    public bool SupportsFast(bool claude) => Uri.TryCreate(Endpoint, UriKind.Absolute, out var uri)
        && uri.Scheme == "https" && uri.IsDefaultPort
        && (claude ? uri.Host == "api.anthropic.com" && Model == "claude-opus-5-5"
                   : uri.Host == "api.openai.com" && Model == "gpt-6.2-sol");
}

internal record Passage(string FileName, string Location, string Text);

internal static class Library
{
    public const string Filter = "*.pdf;*.txt;*.md;*.csv;*.tsv;*.r;*.py;*.sql;*.swift;*.json;*.yaml;*.yml;*.cs";
    public static bool Supported(string path) => Filter.Split(';').Contains("*" + Path.GetExtension(path), StringComparer.OrdinalIgnoreCase);

    public static List<Passage> Read(string path)
    {
        if (new FileInfo(path).Length > 20 * 1024 * 1024) throw new InvalidDataException("File exceeds 20 MB.");
        var name = Path.GetFileName(path);
        List<Passage> result = [];
        void Add(string location, string text)
        {
            text = text.Trim();
            for (int i = 0; i < text.Length; i += 1000)
            {
                result.Add(new(name, location, text.Substring(i, Math.Min(1200, text.Length - i))));
                if (i + 1200 >= text.Length) break;
            }
        }
        var ext = Path.GetExtension(path).ToLowerInvariant();
        if (ext == ".pdf")
        {
            using var pdf = PdfDocument.Open(path);
            foreach (var page in pdf.GetPages())
                Add($"Page {page.Number}", ContentOrderTextExtractor.GetText(page));
        }
        else
        {
            var lines = File.ReadAllLines(path);
            bool table = ext is ".csv" or ".tsv";
            for (int start = 0; start < lines.Length;)
            {
                var chunk = new StringBuilder();
                if (table && start > 0) chunk.AppendLine(lines[0]);
                int end = start;
                do { chunk.AppendLine(lines[end++]); }
                while (end < lines.Length && chunk.Length + lines[end].Length < (table ? 500 : 1100));
                Add($"Lines {start + 1}–{end}", chunk.ToString());
                start = end;
            }
        }
        if (result.Count == 0) throw new InvalidDataException("No readable text. Scanned PDFs need a text layer.");
        return result;
    }

    static readonly HashSet<string> Ignore = new("the and are can did does for from how that this what when where which who why would you your with have about tell was were could please actually mean".Split());
    static HashSet<string> Terms(string text) => Regex.Matches(text.ToLowerInvariant(), @"[\p{L}\p{N}]+")
        .Select(m => m.Value).Where(w => w.Length > 1 && !Ignore.Contains(w)).ToHashSet();

    public static List<Passage> Find(List<Passage> library, string transcript, CancellationToken token)
    {
        var recent = Terms(transcript[Math.Max(0, transcript.Length - 900)..]);
        var question = transcript.Split('\n').LastOrDefault(s => s.Contains('?'));
        var focus = Terms(question ?? transcript[Math.Max(0, transcript.Length - 240)..]);
        var matches = library.Select(p =>
        {
            token.ThrowIfCancellationRequested();
            var words = Terms(p.Text);
            double score = words.Sum(w => (focus.Contains(w) ? 4 : 0) + (recent.Contains(w) ? 1 : 0));
            return (p, score: score / Math.Pow(20 + words.Count, 0.25));
        });
        return matches.Where(x => x.score > 0).OrderByDescending(x => x.score).Take(5).Select(x => x.p).ToList();
    }
}
