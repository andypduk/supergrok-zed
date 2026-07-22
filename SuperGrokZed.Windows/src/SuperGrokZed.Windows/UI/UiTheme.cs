using System.Drawing.Drawing2D;
using System.Drawing.Text;

namespace SuperGrokZed.Windows.UI;

/// <summary>Shared visual tokens for the Windows app (light, calm, modern).</summary>
public static class UiTheme
{
    public static readonly Color Canvas = Color.FromArgb(247, 247, 245);
    public static readonly Color Surface = Color.White;
    public static readonly Color Sidebar = Color.FromArgb(18, 18, 18);
    public static readonly Color SidebarMuted = Color.FromArgb(160, 160, 160);
    public static readonly Color SidebarHover = Color.FromArgb(36, 36, 36);
    public static readonly Color SidebarActive = Color.FromArgb(42, 42, 42);
    public static readonly Color TextPrimary = Color.FromArgb(22, 22, 22);
    public static readonly Color TextSecondary = Color.FromArgb(110, 110, 110);
    public static readonly Color Border = Color.FromArgb(228, 228, 224);
    public static readonly Color Accent = Color.FromArgb(15, 118, 110); // teal — SuperGrok CTA
    public static readonly Color AccentHover = Color.FromArgb(13, 100, 94);
    public static readonly Color Danger = Color.FromArgb(185, 28, 28);
    public static readonly Color Success = Color.FromArgb(21, 128, 61);
    public static readonly Color Warning = Color.FromArgb(180, 83, 9);

    public static Font FontUi(float size = 9.75f, FontStyle style = FontStyle.Regular) =>
        new("Segoe UI", size, style, GraphicsUnit.Point);

    public static Font FontDisplay(float size = 18f, FontStyle style = FontStyle.Bold) =>
        new("Segoe UI Semibold", size, style, GraphicsUnit.Point);

    public static void StyleForm(Form form)
    {
        form.BackColor = Canvas;
        form.Font = FontUi();
        form.ForeColor = TextPrimary;
    }

    public static Button PrimaryButton(string text, int width = 200)
    {
        var btn = new Button
        {
            Text = text,
            Width = width,
            Height = 40,
            FlatStyle = FlatStyle.Flat,
            BackColor = Accent,
            ForeColor = Color.White,
            Font = FontUi(10f, FontStyle.Bold),
            Cursor = Cursors.Hand,
            Margin = new Padding(0, 8, 8, 0),
        };
        btn.FlatAppearance.BorderSize = 0;
        btn.FlatAppearance.MouseOverBackColor = AccentHover;
        return btn;
    }

    public static Button SecondaryButton(string text, int width = 140)
    {
        var btn = new Button
        {
            Text = text,
            Width = width,
            Height = 40,
            FlatStyle = FlatStyle.Flat,
            BackColor = Surface,
            ForeColor = TextPrimary,
            Font = FontUi(9.75f),
            Cursor = Cursors.Hand,
            Margin = new Padding(0, 8, 8, 0),
        };
        btn.FlatAppearance.BorderColor = Border;
        btn.FlatAppearance.BorderSize = 1;
        btn.FlatAppearance.MouseOverBackColor = Color.FromArgb(242, 242, 240);
        return btn;
    }

    public static TextBox Field(int width = 360, bool password = false)
    {
        return new TextBox
        {
            Width = width,
            Height = 32,
            BorderStyle = BorderStyle.FixedSingle,
            Font = FontUi(10f),
            UseSystemPasswordChar = password,
            Margin = new Padding(0, 4, 0, 0),
        };
    }

    public static Label Muted(string text) =>
        new()
        {
            Text = text,
            AutoSize = true,
            ForeColor = TextSecondary,
            Font = FontUi(9f),
            MaximumSize = new Size(520, 0),
        };

    public static Label Heading(string text, float size = 16f) =>
        new()
        {
            Text = text,
            AutoSize = true,
            Font = FontDisplay(size),
            ForeColor = TextPrimary,
            Margin = new Padding(0, 0, 0, 4),
        };

    public static Panel Card()
    {
        var panel = new Panel
        {
            BackColor = Surface,
            Padding = new Padding(20),
            Margin = new Padding(0, 0, 0, 12),
        };
        panel.Paint += (_, e) =>
        {
            using var pen = new Pen(Border);
            var r = panel.ClientRectangle;
            r.Width -= 1;
            r.Height -= 1;
            e.Graphics.DrawRectangle(pen, r);
        };
        return panel;
    }

    public static void EnableDoubleBuffer(Control control)
    {
        typeof(Control).GetProperty("DoubleBuffered",
                System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)
            ?.SetValue(control, true);
    }
}

public sealed class NavButton : Button
{
    public bool IsActive { get; private set; }

    public NavButton(string text)
    {
        Text = text;
        FlatStyle = FlatStyle.Flat;
        Height = 44;
        Dock = DockStyle.Top;
        TextAlign = ContentAlignment.MiddleLeft;
        Padding = new Padding(20, 0, 0, 0);
        Font = UiTheme.FontUi(10f);
        Cursor = Cursors.Hand;
        FlatAppearance.BorderSize = 0;
        SetActive(false);
    }

    public void SetActive(bool active)
    {
        IsActive = active;
        if (active)
        {
            BackColor = UiTheme.SidebarActive;
            ForeColor = Color.White;
            Font = UiTheme.FontUi(10f, FontStyle.Bold);
        }
        else
        {
            BackColor = UiTheme.Sidebar;
            ForeColor = UiTheme.SidebarMuted;
            Font = UiTheme.FontUi(10f);
        }
    }

    protected override void OnMouseEnter(EventArgs e)
    {
        base.OnMouseEnter(e);
        if (!IsActive)
            BackColor = UiTheme.SidebarHover;
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        if (!IsActive)
            BackColor = UiTheme.Sidebar;
    }
}

public sealed class ChoiceCard : Panel
{
    private bool _selected;
    private readonly Label _title;
    private readonly Label _body;
    private readonly Label _badge;

    public event EventHandler? Selected;

    public ChoiceCard(string title, string body, string badge)
    {
        Height = 108;
        Cursor = Cursors.Hand;
        BackColor = UiTheme.Surface;
        Padding = new Padding(18);
        Margin = new Padding(0, 0, 0, 12);
        UiTheme.EnableDoubleBuffer(this);

        _badge = new Label
        {
            Text = badge,
            AutoSize = true,
            Font = UiTheme.FontUi(8f, FontStyle.Bold),
            ForeColor = UiTheme.Accent,
            Location = new Point(18, 14),
        };
        _title = new Label
        {
            Text = title,
            AutoSize = true,
            Font = UiTheme.FontUi(11.5f, FontStyle.Bold),
            ForeColor = UiTheme.TextPrimary,
            Location = new Point(18, 36),
        };
        _body = new Label
        {
            Text = body,
            AutoSize = true,
            Font = UiTheme.FontUi(9f),
            ForeColor = UiTheme.TextSecondary,
            MaximumSize = new Size(460, 0),
            Location = new Point(18, 62),
        };

        Controls.Add(_badge);
        Controls.Add(_title);
        Controls.Add(_body);
        Click += (_, _) => Selected?.Invoke(this, EventArgs.Empty);
        foreach (Control c in Controls)
            c.Click += (_, _) => Selected?.Invoke(this, EventArgs.Empty);

        Paint += (_, e) =>
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            var rect = ClientRectangle;
            rect.Width -= 1;
            rect.Height -= 1;
            using var pen = new Pen(_selected ? UiTheme.Accent : UiTheme.Border, _selected ? 2f : 1f);
            e.Graphics.DrawRectangle(pen, rect);
            if (_selected)
            {
                using var fill = new SolidBrush(Color.FromArgb(18, UiTheme.Accent));
                e.Graphics.FillRectangle(fill, ClientRectangle);
            }
        };
    }

    public void SetSelected(bool selected)
    {
        _selected = selected;
        Invalidate();
    }
}
