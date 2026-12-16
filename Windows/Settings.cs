namespace ZoomPrompter;

internal sealed class Settings : Form
{
    readonly ComboBox provider = new() { DropDownStyle = ComboBoxStyle.DropDownList };
    readonly ComboBox model = new();
    readonly TextBox endpoint = new(), key = new() { UseSystemPasswordChar = true };
    readonly CheckBox fast = new() { Text = "Fast mode (premium pricing)" };
    readonly ListBox files = new();
    readonly List<Passage> library;
    Provider openAI, anthropic;
    bool claude, loading;

    static TextBox Editor(string text) => new() { Multiline = true, AcceptsReturn = true,
        ScrollBars = ScrollBars.Vertical, MaxLength = 0, Text = text };

    public Settings(Preferences prefs)
    {
        Text = "Zoom Prompter  ·  Settings";
        StartPosition = FormStartPosition.CenterParent;
        Font = new("Segoe UI", 10);
        ClientSize = new(640, 530);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = MinimizeBox = false;
        var tabs = new TabControl { Bounds = new(16, 14, 608, 452) };
        Controls.Add(tabs);
        TabPage Page(string title)
        {
            var page = new TabPage(title) { UseVisualStyleBackColor = true };
            tabs.TabPages.Add(page);
            return page;
        }
        void Add(TabPage page, Control control, int y, int height = 30, int x = 18, int width = 558)
        {
            control.SetBounds(x, y, width, height);
            page.Controls.Add(control);
        }
        void LabelAt(TabPage page, string caption, int y) => Add(page, new Label { Text = caption }, y);
        var ai = Page("Assistant");
        provider.Items.AddRange(["OpenAI-compatible", "Anthropic (Claude)"]);
        openAI = prefs.OpenAI;
        anthropic = prefs.Anthropic;
        claude = prefs.Claude;
        provider.SelectedIndex = claude ? 1 : 0;
        LabelAt(ai, "Provider", 14);
        Add(ai, provider, 39);
        LabelAt(ai, "Endpoint  ·  HTTPS or local server", 78);
        Add(ai, endpoint, 102);
        LabelAt(ai, "Model  ·  choose a preset or type a model ID", 140);
        Add(ai, model, 165);
        LabelAt(ai, "API key  ·  optional for a local OpenAI-compatible server", 205);
        Add(ai, key, 230);
        Add(ai, fast, 267);
        var automatic = new CheckBox { Text = "Generate automatically after 3 seconds of finalized speech inactivity", Checked = prefs.Automatic };
        Add(ai, automatic, 304);
        LabelAt(ai, "Requests send transcript text, interview context and matching excerpts.", 350);
        void RefreshFast()
        {
            fast.Enabled = new Provider(endpoint.Text.Trim(), model.Text.Trim()).SupportsFast(claude);
            if (!loading) fast.Checked = false;
        }
        void Populate()
        {
            loading = true;
            var current = claude ? anthropic : openAI;
            model.Items.Clear();
            model.Items.AddRange(claude ? ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"] : ["gpt-5.4-mini", "gpt-6.2-sol"]);
            endpoint.Text = current.Endpoint;
            model.Text = current.Model;
            key.Text = Preferences.Reveal(current.Secret);
            RefreshFast();
            fast.Checked = fast.Enabled && current.Fast;
            loading = false;
        }
        void Store()
        {
            var p = new Provider(endpoint.Text.Trim(), model.Text.Trim(), Preferences.Protect(key.Text.Trim()), fast.Checked);
            if (claude) anthropic = p; else openAI = p;
        }
        endpoint.TextChanged += (_, _) => { if (!loading) key.Clear(); RefreshFast(); };
        model.TextChanged += (_, _) => RefreshFast();
        provider.SelectedIndexChanged += (_, _) => { Store(); claude = provider.SelectedIndex == 1; Populate(); };
        Populate();

        var speech = Page("Speech");
        var engine = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList };
        engine.Items.AddRange(["Vosk English  ·  offline", "Deepgram Nova-3  ·  cloud"]);
        engine.SelectedIndex = prefs.CloudSpeech ? 1 : 0;
        LabelAt(speech, "System audio  ·  stop and restart listening to apply changes", 16);
        Add(speech, engine, 44);
        LabelAt(speech, "Deepgram streams playback audio to the cloud and may incur charges.", 88);
        var deepgram = new TextBox { UseSystemPasswordChar = true, Text = Preferences.Reveal(prefs.Deepgram) };
        LabelAt(speech, "Deepgram API key", 135);
        Add(speech, deepgram, 162);
        LabelAt(speech, "Vocabulary hints  ·  up to 20 short terms, one per line", 210);
        var hints = Editor(prefs.Hints);
        Add(speech, hints, 236, 158);
        void EnableCloud() => deepgram.Enabled = hints.Enabled = engine.SelectedIndex == 1;
        engine.SelectedIndexChanged += (_, _) => EnableCloud();
        EnableCloud();

        var contextPage = Page("Interview context");
        LabelAt(contextPage, "Background information sent with each answer or suggestion", 14);
        var context = Editor(prefs.Context);
        Add(contextPage, context, 45, 352);

        var refs = Page("Library");
        library = [.. prefs.Library];
        var lookup = new CheckBox { Text = "Send up to five matching excerpts with each answer or suggestion", Checked = prefs.Lookup };
        Add(refs, lookup, 12);
        LabelAt(refs, "PDF, text, tables or code  ·  20 MB per file  ·  same names replace prior imports", 52);
        Add(refs, files, 85, 245);
        RefreshFiles();
        var import = new Button { Text = "Import files" };
        var folder = new Button { Text = "Import folder" };
        var remove = new Button { Text = "Remove" };
        Add(refs, import, 350, 35, 18, 140);
        Add(refs, folder, 350, 35, 170, 140);
        Add(refs, remove, 350, 35, 436, 140);
        import.Click += async (_, _) =>
        {
            using var dialog = new OpenFileDialog { Multiselect = true, Filter = "Supported files|" + Library.Filter };
            if (dialog.ShowDialog(this) == DialogResult.OK) await Import(dialog.FileNames);
        };
        folder.Click += async (_, _) =>
        {
            using var dialog = new FolderBrowserDialog();
            if (dialog.ShowDialog(this) == DialogResult.OK)
            {
                try { await Import(Directory.GetFiles(dialog.SelectedPath).Where(Library.Supported)); }
                catch (Exception e) { MessageBox.Show(this, e.Message); }
            }
        };
        remove.Click += (_, _) => { library.RemoveAll(p => p.FileName == files.SelectedItem as string); RefreshFiles(); };

        var cancel = new Button { Text = "Cancel", Bounds = new(388, 480, 112, 35), DialogResult = DialogResult.Cancel };
        var save = new Button { Text = "Save", Bounds = new(510, 480, 112, 35) };
        Controls.AddRange([cancel, save]);
        CancelButton = cancel;
        save.Click += (_, _) =>
        {
            Store();
            prefs.Anthropic = anthropic;
            prefs.OpenAI = openAI;
            prefs.Claude = claude;
            prefs.Automatic = automatic.Checked;
            prefs.Context = context.Text.Trim();
            prefs.CloudSpeech = engine.SelectedIndex == 1;
            prefs.Deepgram = Preferences.Protect(deepgram.Text.Trim());
            prefs.Hints = hints.Text;
            prefs.Lookup = lookup.Checked;
            prefs.Library = library;
            DialogResult = DialogResult.OK;
        };
    }

    void RefreshFiles()
    {
        files.Items.Clear();
        foreach (var name in library.Select(p => p.FileName).Distinct()) files.Items.Add(name);
    }

    async Task Import(IEnumerable<string> paths)
    {
        Enabled = false;
        UseWaitCursor = true;
        List<string> errors = [];
        try
        {
            foreach (var path in paths)
            {
                try
                {
                    var items = await Task.Run(() => Library.Read(path));
                    library.RemoveAll(p => p.FileName.Equals(items[0].FileName, StringComparison.OrdinalIgnoreCase));
                    library.AddRange(items);
                }
                catch (Exception e) { errors.Add(Path.GetFileName(path) + " — " + e.Message); }
            }
            RefreshFiles();
        }
        finally { Enabled = true; UseWaitCursor = false; }
        if (errors.Count > 0) MessageBox.Show(this, string.Join(Environment.NewLine, errors), "Import errors");
    }
}
