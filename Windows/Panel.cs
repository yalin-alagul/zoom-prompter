namespace ZoomPrompter;

internal sealed class Panel : Form
{
    readonly Preferences prefs;
    readonly NotifyIcon tray;
    readonly System.Windows.Forms.Timer delay = new() { Interval = 3000 };
    readonly Label state = Caption("Idle"), status = Caption(""), counts = Caption(""), heading = Caption("");
    readonly Button listen = ButtonFor("Start listening"), action = ButtonFor("Answer"), compact = ButtonFor("Compact"),
        save = ButtonFor("Save"), references = ButtonFor("References");
    readonly RichTextBox transcript = Display(), answer = Display();
    readonly List<string> lines = [];
    string partial = "";
    List<Passage> sources = [];
    CancellationTokenSource? audio, request;
    bool exiting;
    static readonly Color Background = Color.FromArgb(25, 27, 33), Surface = Color.FromArgb(39, 42, 51);
    static Label Caption(string text) => new() { Text = text, AutoSize = true, Margin = new(0, 8, 10, 0) };
    static Button ButtonFor(string text) => new() { Text = text, AutoSize = true, FlatStyle = FlatStyle.Flat,
        BackColor = Surface, ForeColor = Color.White, Padding = new(6, 2, 6, 2), Margin = new(0, 0, 7, 0),
        FlatAppearance = { BorderSize = 0 } };
    static RichTextBox Display() => new() { Dock = DockStyle.Fill, ReadOnly = true, BorderStyle = BorderStyle.None,
        DetectUrls = false, BackColor = Surface, ForeColor = Color.WhiteSmoke, Font = new("Segoe UI", 12) };

    public Panel(Preferences preferences, bool showTray = true)
    {
        prefs = preferences;
        Text = "Zoom Prompter";
        StartPosition = FormStartPosition.CenterScreen;
        Font = new("Segoe UI", 10);
        BackColor = Background;
        ForeColor = Color.WhiteSmoke;
        ClientSize = new(820, 610);
        MinimumSize = new(735, 490);
        TopMost = true;
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new(16), ColumnCount = 1, RowCount = 8 };
        layout.ColumnStyles.Add(new(SizeType.Percent, 100));
        Controls.Add(layout);
        void Row(int index, Control item, int percent = 0)
        {
            layout.RowStyles.Add(percent > 0 ? new RowStyle(SizeType.Percent, percent) : new RowStyle(SizeType.AutoSize));
            layout.Controls.Add(item, 0, index);
        }
        FlowLayoutPanel Bar(params Control[] controls)
        {
            var bar = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, Margin = new(0, 6, 0, 6) };
            bar.Controls.AddRange(controls);
            return bar;
        }
        ComboBox Select(string first, string second, bool value)
        {
            var box = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 136, Margin = new(0, 4, 10, 0) };
            box.Items.AddRange([first, second]);
            box.SelectedIndex = value ? 1 : 0;
            return box;
        }
        var role = Select("Interviewee", "Interviewer", prefs.Interviewer);
        var length = Select("Concise", "Detailed", prefs.Detailed);
        var pin = new CheckBox { Text = "Always on top", Checked = true, AutoSize = true, Margin = new(0, 7, 15, 0) };
        pin.CheckedChanged += (_, _) => TopMost = pin.Checked;
        state.ForeColor = Color.Aquamarine;
        Row(0, Bar(role, length, pin, state));
        heading.ForeColor = Color.FromArgb(198, 178, 255);
        var copy = ButtonFor("Copy");
        Row(1, Bar(heading, save, copy, references));
        answer.BackColor = Color.FromArgb(48, 42, 65);
        Row(2, answer, 50);
        var clear = ButtonFor("Clear chat");
        Row(3, Bar(Caption("Transcript"), compact, clear));
        Row(4, transcript, 50);
        counts.ForeColor = Color.Silver;
        Row(5, counts);
        Row(6, status);
        var saved = ButtonFor("Saved");
        var settings = ButtonFor("Settings");
        action.BackColor = Color.FromArgb(101, 73, 180);
        Row(7, Bar(listen, action, saved, settings));

        void UpdateRole()
        {
            heading.Text = prefs.Interviewer ? "Follow-up questions" : "Draft answer";
            action.Text = prefs.Interviewer ? "Suggest" : "Answer";
        }
        UpdateRole();
        role.SelectedIndexChanged += (_, _) =>
        {
            CancelRequest();
            prefs.Interviewer = role.SelectedIndex == 1;
            UpdateRole();
            ResetDraft();
            Persist();
        };
        length.SelectedIndexChanged += (_, _) => { prefs.Detailed = length.SelectedIndex == 1; Persist(); };
        listen.Click += (_, _) => ToggleAudio();
        action.Click += (_, _) => { if (request != null) CancelRequest(); else Generate(false); };
        compact.Click += (_, _) => Generate(true);
        clear.Click += (_, _) =>
        {
            CancelRequest();
            lines.Clear();
            partial = "";
            RenderTranscript();
            ResetDraft();
            if (audio != null && !audio.IsCancellationRequested) { restart = true; audio.Cancel(); }
        };
        copy.Click += (_, _) => { if (answer.TextLength > 0) Clipboard.SetText(answer.Text); };
        save.Click += (_, _) =>
        {
            if (answer.TextLength == 0) return;
            prefs.Saved.Insert(0, answer.Text);
            Persist();
            save.Enabled = false;
        };
        saved.Click += (_, _) => ShowList(true);
        references.Click += (_, _) => ShowList(false);
        settings.Click += (_, _) =>
        {
            using var dialog = new Settings(prefs);
            if (dialog.ShowDialog(this) == DialogResult.OK) Persist();
        };
        delay.Tick += (_, _) =>
        {
            delay.Stop();
            if (prefs.Automatic && audio != null && request == null) Generate(false);
        };
        var menu = new ContextMenuStrip();
        menu.Items.Add("Show prompter", null, (_, _) => Restore());
        menu.Items.Add("Start / stop listening", null, (_, _) => { Restore(); ToggleAudio(); });
        menu.Items.Add("Quit", null, (_, _) => { exiting = true; Close(); });
        tray = new() { Text = Text, Icon = SystemIcons.Application, ContextMenuStrip = menu, Visible = showTray };
        tray.DoubleClick += (_, _) => Restore();
        Resize += (_, _) => { if (WindowState == FormWindowState.Minimized) Hide(); };
        FormClosing += (_, e) =>
        {
            if (!exiting && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); return; }
            audio?.Cancel();
            CancelRequest();
        };
        ResetDraft();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { tray?.Dispose(); delay.Dispose(); }
        base.Dispose(disposing);
    }

    void Restore() { Show(); WindowState = FormWindowState.Normal; Activate(); }
    void Persist()
    {
        try { prefs.Save(); }
        catch (Exception e) { MessageBox.Show(this, e.Message, "Could not save preferences"); }
    }

    void ShowList(bool saved)
    {
        using var dialog = new Form { Text = saved ? "Saved drafts" : "References", ClientSize = new(680, 475),
            StartPosition = FormStartPosition.CenterParent, BackColor = Background, Padding = new(16), Font = Font };
        var view = Display();
        dialog.Controls.Add(view);
        if (saved)
        {
            var list = new ListBox { Dock = DockStyle.Top, Height = 130 };
            var remove = ButtonFor("Delete selected draft");
            remove.Dock = DockStyle.Bottom;
            void RefreshList()
            {
                list.Items.Clear();
                view.Text = "No saved drafts yet.";
                foreach (var draft in prefs.Saved) list.Items.Add(draft.ReplaceLineEndings(" "));
                if (list.Items.Count > 0) list.SelectedIndex = 0;
            }
            list.SelectedIndexChanged += (_, _) => { if (list.SelectedIndex >= 0) view.Text = prefs.Saved[list.SelectedIndex]; };
            remove.Click += (_, _) =>
            {
                if (list.SelectedIndex < 0) return;
                prefs.Saved.RemoveAt(list.SelectedIndex);
                Persist();
                RefreshList();
            };
            dialog.Controls.AddRange([list, remove]);
            RefreshList();
        }
        else view.Text = string.Join("\n\n", sources.Select(p => $"{p.FileName}  ·  {p.Location}  ·  {p.Text.Length:N0} characters\n{p.Text}"));
        dialog.ShowDialog(this);
    }

    void ResetDraft()
    {
        answer.Clear();
        save.Enabled = references.Enabled = false;
        sources = [];
        counts.Text = status.Text = "";
    }

    string Conversation => string.Join("\n\n", lines);
    void RenderTranscript()
    {
        transcript.Text = (Conversation + "\n\n" + partial).Trim();
        transcript.SelectionStart = transcript.TextLength;
        transcript.ScrollToCaret();
        compact.Enabled = lines.Count > 0 && request == null;
    }

    bool restart;
    async void ToggleAudio()
    {
        if (audio != null) { restart = false; audio.Cancel(); delay.Stop(); return; }
        using var session = audio = new();
        var cloud = prefs.CloudSpeech;
        var secret = prefs.Deepgram;
        var hints = prefs.Hints;
        state.Text = "Starting…";
        listen.Text = "Stop listening";
        void Post(Action update)
        {
            if (!IsHandleCreated || IsDisposed) return;
            BeginInvoke(() => { if (audio == session && !session.IsCancellationRequested) update(); });
        }
        try
        {
            await Task.Run(() => Speech.Listen(cloud, secret, hints,
                () => Post(() => state.Text = cloud ? "Listening  ·  Deepgram" : "Listening  ·  Offline"),
                (text, final) => Post(() =>
                {
                    if (!final && text == partial) return;
                    partial = final ? "" : text;
                    if (final && text.Length > 0)
                    {
                        lines.Add(text);
                        if (prefs.Automatic) { delay.Stop(); delay.Start(); }
                    }
                    RenderTranscript();
                }), session.Token));
        }
        catch (OperationCanceledException) when (session.IsCancellationRequested) { }
        catch (Exception e) { if (!session.IsCancellationRequested) status.Text = "Audio: " + e.GetBaseException().Message; }
        finally
        {
            if (partial.Length > 0) lines.Add(partial);
            partial = "";
            audio = null;
            state.Text = "Idle";
            listen.Text = "Start listening";
            delay.Stop();
            RenderTranscript();
            if (restart && !exiting) { restart = false; ToggleAudio(); }
        }
    }

    void CancelRequest()
    {
        delay.Stop();
        request?.Cancel();
        request = null;
        action.Text = prefs.Interviewer ? "Suggest" : "Answer";
        status.Text = "";
        compact.Enabled = lines.Count > 0;
    }

    async void Generate(bool summarize)
    {
        delay.Stop();
        var text = summarize ? Conversation : (Conversation + "\n\n" + partial).Trim();
        if (text.Length == 0) { status.Text = "Start listening and wait for speech."; return; }
        int snapshot = lines.Count;
        using var operation = request = new();
        operation.CancelAfter(TimeSpan.FromSeconds(60));
        var token = operation.Token;
        bool claude = prefs.Claude;
        var provider = claude ? prefs.Anthropic : prefs.OpenAI;
        var library = prefs.Library;
        var prompt = new Prompt(text, summarize ? "" : prefs.Context, [], prefs.Interviewer, prefs.Detailed, summarize);
        if (!summarize) ResetDraft();
        action.Text = "Cancel";
        compact.Enabled = false;
        status.Text = summarize ? "Compacting…" : "Drafting…";
        try
        {
            if (!summarize && prefs.Lookup && library.Count > 0)
                prompt = prompt with { Sources = await Task.Run(() => Library.Find(library, prompt.Excerpt, token), token) };
            token.ThrowIfCancellationRequested();
            using var message = Assistant.Request(provider, claude, prompt);
            counts.Text = prompt.Counts;
            if (!summarize)
            {
                sources = prompt.Sources;
                references.Enabled = sources.Count > 0;
            }
            var result = await Assistant.Run(message, claude, summarize,
                value => { if (request == operation) answer.Text = value; }, token);
            token.ThrowIfCancellationRequested();
            if (summarize)
            {
                lines.RemoveRange(0, snapshot);
                lines.Insert(0, "Earlier conversation summary:\n" + result);
                RenderTranscript();
            }
            else { answer.Text = result; save.Enabled = true; }
            status.Text = "";
        }
        catch (Exception e)
        {
            if (request == operation) status.Text = token.IsCancellationRequested ? "Request timed out." : e.Message;
        }
        finally
        {
            if (request == operation)
            {
                request = null;
                action.Text = prefs.Interviewer ? "Suggest" : "Answer";
                compact.Enabled = lines.Count > 0;
            }
        }
    }
}
