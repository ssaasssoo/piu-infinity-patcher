using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

namespace PIUInfinityPatcher
{
    static class Theme
    {
        public static readonly Color WindowBg    = Color.FromArgb(18, 22, 31);     // #12161F
        public static readonly Color CardBg      = Color.FromArgb(27, 34, 48);     // #1B2230
        public static readonly Color CardHover   = Color.FromArgb(33, 42, 60);     // #212A3C
        public static readonly Color CardSelect  = Color.FromArgb(24, 44, 66);     // #182C42
        public static readonly Color Border      = Color.FromArgb(43, 53, 72);     // #2B3548
        public static readonly Color InputBg     = Color.FromArgb(15, 20, 29);     // #0F141D
        public static readonly Color TextPrimary = Color.FromArgb(241, 245, 249);  // #F1F5F9
        public static readonly Color TextMuted   = Color.FromArgb(148, 163, 184);  // #94A3B8
        public static readonly Color Accent      = Color.FromArgb(14, 165, 233);   // #0EA5E9
        public static readonly Color AccentHover = Color.FromArgb(56, 189, 248);   // #38BDF8
        public static readonly Color BtnBg       = Color.FromArgb(39, 49, 68);     // #273144
        public static readonly Color BtnHover    = Color.FromArgb(52, 65, 89);     // #344159
        public static readonly Color Success     = Color.FromArgb(34, 197, 94);    // #22C55E
        public static readonly Color SuccessBg   = Color.FromArgb(20, 50, 35);
        public static readonly Color Warning     = Color.FromArgb(245, 158, 11);   // #F59E0B
        public static readonly Color WarningBg   = Color.FromArgb(58, 42, 16);
        public static readonly Color Danger      = Color.FromArgb(239, 68, 68);    // #EF4444
        public static readonly Color DangerBg    = Color.FromArgb(62, 24, 29);
        public static readonly Color InfoCyan    = Color.FromArgb(56, 189, 248);   // #38BDF8
    }

    internal class DarkProgressBar : Control
    {
        private int _value;
        private int _maximum = 100;
        private Color _barColor = Theme.Accent;

        public DarkProgressBar()
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.ResizeRedraw |
                     ControlStyles.UserPaint, true);
            Height = 14;
        }

        public int Value
        {
            get { return _value; }
            set
            {
                int v = value;
                if (v < 0) v = 0;
                if (v > _maximum) v = _maximum;
                if (_value != v)
                {
                    _value = v;
                    Invalidate();
                }
            }
        }

        public int Maximum
        {
            get { return _maximum; }
            set
            {
                _maximum = value > 0 ? value : 100;
                if (_value > _maximum) _value = _maximum;
                Invalidate();
            }
        }

        public Color BarColor
        {
            get { return _barColor; }
            set
            {
                _barColor = value;
                Invalidate();
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Rectangle rect = ClientRectangle;
            if (rect.Width <= 0 || rect.Height <= 0) return;

            using (GraphicsPath track = RoundRect(new Rectangle(0, 0, rect.Width - 1, rect.Height - 1), rect.Height / 2))
            using (SolidBrush trackBrush = new SolidBrush(Theme.InputBg))
            using (Pen borderPen = new Pen(Theme.Border, 1f))
            {
                g.FillPath(trackBrush, track);
                g.DrawPath(borderPen, track);
            }

            if (_value > 0 && _maximum > 0)
            {
                int fillW = (int)Math.Round((rect.Width - 2) * ((double)_value / (double)_maximum));
                if (fillW < rect.Height - 2 && _value > 0) fillW = Math.Min(rect.Width - 2, rect.Height - 2);
                if (fillW > 0)
                {
                    Rectangle fillRect = new Rectangle(1, 1, fillW, rect.Height - 2);
                    using (GraphicsPath fillPath = RoundRect(fillRect, fillRect.Height / 2))
                    using (SolidBrush fillBrush = new SolidBrush(_barColor))
                    {
                        g.FillPath(fillBrush, fillPath);
                    }
                }
            }
        }

        private static GraphicsPath RoundRect(Rectangle r, int radius)
        {
            GraphicsPath p = new GraphicsPath();
            int d = radius * 2;
            if (d > r.Height) d = r.Height;
            if (d > r.Width) d = r.Width;
            if (d <= 0)
            {
                p.AddRectangle(r);
                return p;
            }
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }
    }

    internal class GpuCard : Panel
    {
        public string ModeKey;
        public RadioButton Radio;
        private Label _titleLabel;
        private Label _descLabel;
        private bool _selected;
        private bool _hovered;

        public GpuCard(string modeKey, string title, string description, bool isDefault)
        {
            ModeKey = modeKey;
            SetStyle(ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.ResizeRedraw |
                     ControlStyles.UserPaint, true);
            BackColor = Theme.CardBg;
            Cursor = Cursors.Hand;
            Padding = new Padding(12, 10, 12, 10);

            Radio = new RadioButton();
            Radio.Text = "";
            Radio.AutoSize = true;
            Radio.Location = new Point(12, 14);
            Radio.Checked = isDefault;
            Radio.BackColor = Color.Transparent;
            Radio.Cursor = Cursors.Hand;
            Controls.Add(Radio);

            _titleLabel = new Label();
            _titleLabel.Text = title;
            _titleLabel.Font = new Font("Segoe UI", 9.5f, FontStyle.Bold);
            _titleLabel.ForeColor = Theme.TextPrimary;
            _titleLabel.BackColor = Color.Transparent;
            _titleLabel.Location = new Point(34, 9);
            _titleLabel.AutoSize = true;
            _titleLabel.Cursor = Cursors.Hand;
            Controls.Add(_titleLabel);

            _descLabel = new Label();
            _descLabel.Text = description;
            _descLabel.Font = new Font("Segoe UI", 8.25f, FontStyle.Regular);
            _descLabel.ForeColor = Theme.TextMuted;
            _descLabel.BackColor = Color.Transparent;
            _descLabel.Location = new Point(34, 30);
            _descLabel.Size = new Size(200, 34);
            _descLabel.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            _descLabel.Cursor = Cursors.Hand;
            Controls.Add(_descLabel);

            _selected = isDefault;

            EventHandler enterH = delegate { _hovered = true; UpdateVisuals(); };
            EventHandler leaveH = delegate { _hovered = false; UpdateVisuals(); };
            Click += OnCardClick;
            _titleLabel.Click += OnCardClick;
            _descLabel.Click += OnCardClick;
            MouseEnter += enterH;
            MouseLeave += leaveH;
            _titleLabel.MouseEnter += enterH;
            _titleLabel.MouseLeave += leaveH;
            _descLabel.MouseEnter += enterH;
            _descLabel.MouseLeave += leaveH;
            Radio.MouseEnter += enterH;
            Radio.MouseLeave += leaveH;
        }

        public event EventHandler CardSelected;

        public void SetSelected(bool selected)
        {
            _selected = selected;
            if (Radio.Checked != selected) Radio.Checked = selected;
            UpdateVisuals();
        }

        private void OnCardClick(object sender, EventArgs e)
        {
            if (CardSelected != null) CardSelected(this, EventArgs.Empty);
        }

        private void UpdateVisuals()
        {
            BackColor = _selected ? Theme.CardSelect : (_hovered ? Theme.CardHover : Theme.CardBg);
            Invalidate();
        }

        protected override void OnResize(EventArgs eventargs)
        {
            base.OnResize(eventargs);
            if (_descLabel != null)
            {
                _descLabel.Width = Math.Max(60, Width - 46);
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Color borderCol = _selected ? Theme.Accent : (_hovered ? Color.FromArgb(72, 90, 120) : Theme.Border);
            float penW = _selected ? 2f : 1f;
            using (Pen pen = new Pen(borderCol, penW))
            {
                e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
            }
        }
    }

    internal class MainForm : Form
    {
        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        private static readonly Regex AnsiRegex = new Regex(@"\x1B\[[0-9;]*[A-Za-z]", RegexOptions.Compiled);

        private Label _wslBadge;
        private Button _btnInstallWsl;
        private Button _btnRecheckWsl;

        private TextBox _txtInput;
        private Button _btnBrowseInput;
        private Label _lblInputInfo;

        private TextBox _txtOutput;
        private Button _btnBrowseOutput;
        private Label _lblOutputInfo;

        private GpuCard _cardNvOpen;
        private GpuCard _cardNvLegacy;
        private GpuCard _cardMesa;

        private Label _lblNvRun;
        private TextBox _txtNvRun;
        private Button _btnBrowseNvRun;
        private Button _btnClearNvRun;

        private Button _btnPatch;
        private Button _btnValidate;
        private Button _btnCancel;
        private Button _btnOpenFolder;
        private Button _btnCopyLog;

        private Label _lblStage;
        private Label _lblPercent;
        private DarkProgressBar _progressBar;
        private RichTextBox _logBox;

        private bool _wslReady;
        private string _wslDistro = "";
        private string _gpuMode = "nvidia-open";
        private bool _outputManuallyEdited;
        private bool _isBusy;
        private volatile bool _cancelRequested;
        private Process _activeProc;
        private readonly object _procLock = new object();
        private string _lastSuccessOutput = "";
        private StringBuilder _logBuffer = new StringBuilder();
        private int _lastExitCode = -1;
        private ManualResetEvent _runDoneEvent = new ManualResetEvent(true);

        // Self-test mode fields
        private string _selfTestClassicImg;
        private string _selfTestInvalidImg;
        private string _selfTestOutFile;

        public MainForm(string initialImagePath, string selfTestClassic, string selfTestInvalid, string selfTestOut)
        {
            _selfTestClassicImg = selfTestClassic;
            _selfTestInvalidImg = selfTestInvalid;
            _selfTestOutFile = selfTestOut;

            BuildUi();

            try
            {
                Icon assoc = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
                if (assoc != null) Icon = assoc;
            }
            catch { }

            if (!string.IsNullOrEmpty(initialImagePath) && File.Exists(initialImagePath))
            {
                SetInputImage(initialImagePath);
            }

            Shown += OnFormShown;
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            try
            {
                int useDark = 1;
                if (DwmSetWindowAttribute(Handle, 20, ref useDark, sizeof(int)) != 0)
                {
                    DwmSetWindowAttribute(Handle, 19, ref useDark, sizeof(int));
                }
            }
            catch { }
        }

        private void BuildUi()
        {
            Text = "Pump It Up Infinity 1.1 — Modernization Patcher";
            ClientSize = new Size(860, 740);
            MinimumSize = new Size(820, 680);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Theme.WindowBg;
            ForeColor = Theme.TextPrimary;
            Font = new Font("Segoe UI", 9f, FontStyle.Regular);
            AllowDrop = true;
            DragEnter += OnFormDragEnter;
            DragDrop += OnFormDragDrop;
            FormClosing += OnFormClosing;

            // ---- Header ----
            Label lblTitle = new Label();
            lblTitle.Text = "Pump It Up Infinity 1.1 — Modernization Patcher";
            lblTitle.Font = new Font("Segoe UI", 15f, FontStyle.Bold);
            lblTitle.ForeColor = Theme.TextPrimary;
            lblTitle.Location = new Point(22, 16);
            lblTitle.AutoSize = true;
            Controls.Add(lblTitle);

            Label lblSub = new Label();
            lblSub.Text = "Rebuilds the system partition onto Debian 12 (Linux 6.1) with dual UEFI + BIOS boot. Your original .img is never modified.";
            lblSub.Font = new Font("Segoe UI", 8.75f, FontStyle.Regular);
            lblSub.ForeColor = Theme.TextMuted;
            lblSub.Location = new Point(24, 46);
            lblSub.AutoSize = true;
            Controls.Add(lblSub);

            // WSL2 Status Pill
            _wslBadge = new Label();
            _wslBadge.Text = "Checking WSL2...";
            _wslBadge.Font = new Font("Segoe UI", 8.5f, FontStyle.Bold);
            _wslBadge.ForeColor = Theme.TextMuted;
            _wslBadge.BackColor = Theme.CardBg;
            _wslBadge.TextAlign = ContentAlignment.MiddleCenter;
            _wslBadge.Location = new Point(620, 18);
            _wslBadge.Size = new Size(218, 28);
            _wslBadge.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _wslBadge.BorderStyle = BorderStyle.FixedSingle;
            Controls.Add(_wslBadge);

            _btnInstallWsl = CreateSecondaryButton("Install WSL2", new Point(620, 50), new Size(128, 26));
            _btnInstallWsl.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnInstallWsl.Visible = false;
            _btnInstallWsl.Click += OnInstallWslClick;
            Controls.Add(_btnInstallWsl);

            _btnRecheckWsl = CreateSecondaryButton("Recheck", new Point(754, 50), new Size(84, 26));
            _btnRecheckWsl.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnRecheckWsl.Visible = false;
            _btnRecheckWsl.Click += delegate { CheckWslAsync(); };
            Controls.Add(_btnRecheckWsl);

            // ---- Card 1: Source & Output Images ----
            Panel cardFiles = CreateCardPanel(new Point(22, 84), new Size(816, 134));
            cardFiles.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            Controls.Add(cardFiles);

            Label lblFilesTitle = CreateSectionHeader("SOURCE & OUTPUT IMAGES", new Point(16, 12));
            cardFiles.Controls.Add(lblFilesTitle);

            Label lblIn = new Label();
            lblIn.Text = "Input .img:";
            lblIn.ForeColor = Theme.TextPrimary;
            lblIn.Location = new Point(16, 40);
            lblIn.Size = new Size(82, 24);
            lblIn.TextAlign = ContentAlignment.MiddleLeft;
            cardFiles.Controls.Add(lblIn);

            _txtInput = CreateDarkTextBox(new Point(102, 39), new Size(588, 26));
            _txtInput.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            _txtInput.TextChanged += OnInputTextChanged;
            cardFiles.Controls.Add(_txtInput);

            _btnBrowseInput = CreateSecondaryButton("Browse...", new Point(698, 38), new Size(102, 28));
            _btnBrowseInput.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnBrowseInput.Click += OnBrowseInputClick;
            cardFiles.Controls.Add(_btnBrowseInput);

            _lblInputInfo = new Label();
            _lblInputInfo.Text = "Drag and drop a Classic Infinity 1.1 .img file anywhere on this window.";
            _lblInputInfo.Font = new Font("Segoe UI", 8.25f, FontStyle.Regular);
            _lblInputInfo.ForeColor = Theme.TextMuted;
            _lblInputInfo.Location = new Point(102, 66);
            _lblInputInfo.Size = new Size(696, 18);
            _lblInputInfo.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            cardFiles.Controls.Add(_lblInputInfo);

            Label lblOut = new Label();
            lblOut.Text = "Output .img:";
            lblOut.ForeColor = Theme.TextPrimary;
            lblOut.Location = new Point(16, 89);
            lblOut.Size = new Size(82, 24);
            lblOut.TextAlign = ContentAlignment.MiddleLeft;
            cardFiles.Controls.Add(lblOut);

            _txtOutput = CreateDarkTextBox(new Point(102, 88), new Size(588, 26));
            _txtOutput.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            _txtOutput.TextChanged += OnOutputTextChanged;
            cardFiles.Controls.Add(_txtOutput);

            _btnBrowseOutput = CreateSecondaryButton("Save As...", new Point(698, 87), new Size(102, 28));
            _btnBrowseOutput.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnBrowseOutput.Click += OnBrowseOutputClick;
            cardFiles.Controls.Add(_btnBrowseOutput);

            _lblOutputInfo = new Label();
            _lblOutputInfo.Text = "";
            _lblOutputInfo.Font = new Font("Segoe UI", 8.25f, FontStyle.Regular);
            _lblOutputInfo.ForeColor = Theme.TextMuted;
            _lblOutputInfo.Location = new Point(102, 114);
            _lblOutputInfo.Size = new Size(696, 18);
            _lblOutputInfo.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            cardFiles.Controls.Add(_lblOutputInfo);

            // ---- Card 2: GPU Driver Profile ----
            Panel cardGpu = CreateCardPanel(new Point(22, 232), new Size(816, 152));
            cardGpu.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            Controls.Add(cardGpu);

            Label lblGpuTitle = CreateSectionHeader("TARGET GPU DRIVER PROFILE", new Point(16, 12));
            cardGpu.Controls.Add(lblGpuTitle);

            TableLayoutPanel gpuGrid = new TableLayoutPanel();
            gpuGrid.Location = new Point(16, 36);
            gpuGrid.Size = new Size(784, 70);
            gpuGrid.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            gpuGrid.ColumnCount = 3;
            gpuGrid.RowCount = 1;
            gpuGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.33f));
            gpuGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.33f));
            gpuGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.34f));
            gpuGrid.Margin = new Padding(0);
            gpuGrid.Padding = new Padding(0);
            cardGpu.Controls.Add(gpuGrid);

            _cardNvOpen = new GpuCard(
                "nvidia-open",
                "Modern NVIDIA (Open)",
                "GTX 16xx, RTX 20 / 30 / 40 / 50\nDriver 580.95.05 open modules",
                true);
            _cardNvOpen.Dock = DockStyle.Fill;
            _cardNvOpen.Margin = new Padding(0, 0, 6, 0);
            _cardNvOpen.CardSelected += OnGpuCardSelected;
            _cardNvOpen.Radio.CheckedChanged += OnGpuRadioChanged;

            _cardNvLegacy = new GpuCard(
                "nvidia-legacy",
                "Legacy NVIDIA (Closed)",
                "GTX 750/900 Maxwell, GTX 10xx\nDriver 580.95.05 proprietary",
                false);
            _cardNvLegacy.Dock = DockStyle.Fill;
            _cardNvLegacy.Margin = new Padding(3, 0, 3, 0);
            _cardNvLegacy.CardSelected += OnGpuCardSelected;
            _cardNvLegacy.Radio.CheckedChanged += OnGpuRadioChanged;

            _cardMesa = new GpuCard(
                "mesa",
                "AMD / Intel (Mesa)",
                "Radeon, Intel UHD / Iris / Arc\nDebian 12 Mesa 64 + 32-bit",
                false);
            _cardMesa.Dock = DockStyle.Fill;
            _cardMesa.Margin = new Padding(6, 0, 0, 0);
            _cardMesa.CardSelected += OnGpuCardSelected;
            _cardMesa.Radio.CheckedChanged += OnGpuRadioChanged;

            gpuGrid.Controls.Add(_cardNvOpen, 0, 0);
            gpuGrid.Controls.Add(_cardNvLegacy, 1, 0);
            gpuGrid.Controls.Add(_cardMesa, 2, 0);

            _lblNvRun = new Label();
            _lblNvRun.Text = "Local NVIDIA .run (optional):";
            _lblNvRun.ForeColor = Theme.TextMuted;
            _lblNvRun.Location = new Point(16, 117);
            _lblNvRun.Size = new Size(168, 24);
            _lblNvRun.TextAlign = ContentAlignment.MiddleLeft;
            cardGpu.Controls.Add(_lblNvRun);

            _txtNvRun = CreateDarkTextBox(new Point(188, 116), new Size(432, 26));
            _txtNvRun.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            cardGpu.Controls.Add(_txtNvRun);

            _btnBrowseNvRun = CreateSecondaryButton("Browse...", new Point(628, 115), new Size(92, 28));
            _btnBrowseNvRun.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnBrowseNvRun.Click += OnBrowseNvRunClick;
            cardGpu.Controls.Add(_btnBrowseNvRun);

            _btnClearNvRun = CreateSecondaryButton("Clear", new Point(726, 115), new Size(74, 28));
            _btnClearNvRun.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnClearNvRun.Click += delegate { _txtNvRun.Text = ""; };
            cardGpu.Controls.Add(_btnClearNvRun);

            // ---- Action Buttons ----
            _btnPatch = new Button();
            _btnPatch.Text = "Patch Image";
            _btnPatch.Font = new Font("Segoe UI", 9.75f, FontStyle.Bold);
            _btnPatch.BackColor = Theme.Accent;
            _btnPatch.ForeColor = Color.White;
            _btnPatch.FlatStyle = FlatStyle.Flat;
            _btnPatch.FlatAppearance.BorderSize = 0;
            _btnPatch.FlatAppearance.MouseOverBackColor = Theme.AccentHover;
            _btnPatch.Location = new Point(22, 398);
            _btnPatch.Size = new Size(164, 38);
            _btnPatch.Cursor = Cursors.Hand;
            _btnPatch.Click += delegate { StartRun(false); };
            Controls.Add(_btnPatch);

            _btnValidate = CreateSecondaryButton("Validate (Dry-Run)", new Point(196, 398), new Size(148, 38));
            _btnValidate.Click += delegate { StartRun(true); };
            Controls.Add(_btnValidate);

            _btnCancel = CreateSecondaryButton("Cancel", new Point(354, 398), new Size(96, 38));
            _btnCancel.Enabled = false;
            _btnCancel.Click += OnCancelClick;
            Controls.Add(_btnCancel);

            _btnOpenFolder = CreateSecondaryButton("Open Output Folder", new Point(584, 398), new Size(154, 38));
            _btnOpenFolder.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnOpenFolder.Enabled = false;
            _btnOpenFolder.Click += OnOpenFolderClick;
            Controls.Add(_btnOpenFolder);

            _btnCopyLog = CreateSecondaryButton("Copy Log", new Point(748, 398), new Size(90, 38));
            _btnCopyLog.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnCopyLog.Click += OnCopyLogClick;
            Controls.Add(_btnCopyLog);

            // ---- Progress & Live Log ----
            Panel cardLog = CreateCardPanel(new Point(22, 450), new Size(816, 268));
            cardLog.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;
            Controls.Add(cardLog);

            _lblStage = new Label();
            _lblStage.Text = "Ready.";
            _lblStage.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
            _lblStage.ForeColor = Theme.TextPrimary;
            _lblStage.Location = new Point(16, 12);
            _lblStage.Size = new Size(680, 20);
            _lblStage.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            cardLog.Controls.Add(_lblStage);

            _lblPercent = new Label();
            _lblPercent.Text = "0%";
            _lblPercent.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
            _lblPercent.ForeColor = Theme.AccentHover;
            _lblPercent.TextAlign = ContentAlignment.MiddleRight;
            _lblPercent.Location = new Point(720, 12);
            _lblPercent.Size = new Size(80, 20);
            _lblPercent.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            cardLog.Controls.Add(_lblPercent);

            _progressBar = new DarkProgressBar();
            _progressBar.Location = new Point(16, 36);
            _progressBar.Size = new Size(784, 14);
            _progressBar.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            cardLog.Controls.Add(_progressBar);

            _logBox = new RichTextBox();
            _logBox.ReadOnly = true;
            _logBox.BackColor = Theme.InputBg;
            _logBox.ForeColor = Theme.TextPrimary;
            _logBox.BorderStyle = BorderStyle.FixedSingle;
            _logBox.Font = new Font("Consolas", 8.75f, FontStyle.Regular);
            _logBox.WordWrap = false;
            _logBox.ScrollBars = RichTextBoxScrollBars.Both;
            _logBox.Location = new Point(16, 58);
            _logBox.Size = new Size(784, 194);
            _logBox.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;
            cardLog.Controls.Add(_logBox);

            UpdateGpuSelectionUi();
        }

        private static Panel CreateCardPanel(Point loc, Size size)
        {
            Panel p = new Panel();
            p.Location = loc;
            p.Size = size;
            p.BackColor = Theme.CardBg;
            p.Paint += delegate(object s, PaintEventArgs e)
            {
                Panel pnl = (Panel)s;
                using (Pen pen = new Pen(Theme.Border, 1f))
                {
                    e.Graphics.DrawRectangle(pen, 0, 0, pnl.Width - 1, pnl.Height - 1);
                }
            };
            return p;
        }

        private static Label CreateSectionHeader(string text, Point loc)
        {
            Label l = new Label();
            l.Text = text;
            l.Font = new Font("Segoe UI", 8f, FontStyle.Bold);
            l.ForeColor = Theme.TextMuted;
            l.Location = loc;
            l.AutoSize = true;
            return l;
        }

        private static TextBox CreateDarkTextBox(Point loc, Size size)
        {
            TextBox tb = new TextBox();
            tb.Location = loc;
            tb.Size = size;
            tb.BackColor = Theme.InputBg;
            tb.ForeColor = Theme.TextPrimary;
            tb.BorderStyle = BorderStyle.FixedSingle;
            return tb;
        }

        private static Button CreateSecondaryButton(string text, Point loc, Size size)
        {
            Button b = new Button();
            b.Text = text;
            b.Location = loc;
            b.Size = size;
            b.BackColor = Theme.BtnBg;
            b.ForeColor = Theme.TextPrimary;
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderColor = Theme.Border;
            b.FlatAppearance.BorderSize = 1;
            b.FlatAppearance.MouseOverBackColor = Theme.BtnHover;
            b.Cursor = Cursors.Hand;
            return b;
        }

        private void OnFormShown(object sender, EventArgs e)
        {
            if (!string.IsNullOrEmpty(_selfTestClassicImg))
            {
                ThreadPool.QueueUserWorkItem(delegate { RunSelfTest(); });
            }
            else
            {
                CheckWslAsync();
            }
        }

        private void OnFormDragEnter(object sender, DragEventArgs e)
        {
            if (!_isBusy && e.Data != null && e.Data.GetDataPresent(DataFormats.FileDrop))
            {
                string[] files = e.Data.GetData(DataFormats.FileDrop) as string[];
                if (files != null && files.Length > 0 && File.Exists(files[0]))
                {
                    e.Effect = DragDropEffects.Copy;
                    return;
                }
            }
            e.Effect = DragDropEffects.None;
        }

        private void OnFormDragDrop(object sender, DragEventArgs e)
        {
            if (_isBusy) return;
            string[] files = e.Data.GetData(DataFormats.FileDrop) as string[];
            if (files != null && files.Length > 0 && File.Exists(files[0]))
            {
                SetInputImage(files[0]);
            }
        }

        private void OnFormClosing(object sender, FormClosingEventArgs e)
        {
            if (_isBusy)
            {
                DialogResult dr = MessageBox.Show(
                    "A patcher task is currently running.\n\nCancel it and close the window?",
                    "Patcher Running",
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Warning);
                if (dr != DialogResult.Yes)
                {
                    e.Cancel = true;
                    return;
                }
                CancelActiveProcess();
            }
        }

        private void OnGpuCardSelected(object sender, EventArgs e)
        {
            if (_isBusy) return;
            GpuCard card = sender as GpuCard;
            if (card == null) return;
            SetGpuMode(card.ModeKey);
        }

        private void OnGpuRadioChanged(object sender, EventArgs e)
        {
            if (_isBusy) return;
            RadioButton rb = sender as RadioButton;
            if (rb == null || !rb.Checked) return;
            GpuCard card = rb.Parent as GpuCard;
            if (card != null && _gpuMode != card.ModeKey)
            {
                SetGpuMode(card.ModeKey);
            }
        }

        private void SetGpuMode(string mode)
        {
            _gpuMode = mode;
            UpdateGpuSelectionUi();
            if (!_outputManuallyEdited && !string.IsNullOrEmpty(_txtInput.Text))
            {
                SetDefaultOutputFromInput(_txtInput.Text);
            }
        }

        private void UpdateGpuSelectionUi()
        {
            _cardNvOpen.SetSelected(_gpuMode == "nvidia-open");
            _cardNvLegacy.SetSelected(_gpuMode == "nvidia-legacy");
            _cardMesa.SetSelected(_gpuMode == "mesa");

            bool allowNvRun = (_gpuMode != "mesa") && !_isBusy;
            _lblNvRun.Enabled = (_gpuMode != "mesa");
            _txtNvRun.Enabled = allowNvRun;
            _btnBrowseNvRun.Enabled = allowNvRun;
            _btnClearNvRun.Enabled = allowNvRun;
        }

        private void OnBrowseInputClick(object sender, EventArgs e)
        {
            using (OpenFileDialog dlg = new OpenFileDialog())
            {
                dlg.Title = "Select original Classic Pump It Up Infinity 1.1 HDD Image (.img)";
                dlg.Filter = "Disk Images (*.img)|*.img|All Files (*.*)|*.*";
                dlg.CheckFileExists = true;
                if (dlg.ShowDialog(this) == DialogResult.OK)
                {
                    SetInputImage(dlg.FileName);
                }
            }
        }

        private void OnBrowseOutputClick(object sender, EventArgs e)
        {
            using (SaveFileDialog dlg = new SaveFileDialog())
            {
                dlg.Title = "Choose Output Patched Image Path";
                dlg.Filter = "Disk Images (*.img)|*.img|All Files (*.*)|*.*";
                dlg.DefaultExt = "img";
                dlg.AddExtension = true;
                dlg.OverwritePrompt = true;
                if (!string.IsNullOrEmpty(_txtOutput.Text))
                {
                    try
                    {
                        dlg.InitialDirectory = Path.GetDirectoryName(_txtOutput.Text);
                        dlg.FileName = Path.GetFileName(_txtOutput.Text);
                    }
                    catch { }
                }
                if (dlg.ShowDialog(this) == DialogResult.OK)
                {
                    _outputManuallyEdited = true;
                    _txtOutput.Text = dlg.FileName;
                    UpdateOutputSpaceLabel();
                }
            }
        }

        private void OnBrowseNvRunClick(object sender, EventArgs e)
        {
            using (OpenFileDialog dlg = new OpenFileDialog())
            {
                dlg.Title = "Select Local NVIDIA Linux Driver Installer (.run)";
                dlg.Filter = "NVIDIA Installer (*.run)|*.run|All Files (*.*)|*.*";
                dlg.CheckFileExists = true;
                if (dlg.ShowDialog(this) == DialogResult.OK)
                {
                    _txtNvRun.Text = dlg.FileName;
                }
            }
        }

        private void SetInputImage(string path)
        {
            _outputManuallyEdited = false;
            _txtInput.Text = path;
            SetDefaultOutputFromInput(path);
            UpdateInputInfoLabel();
            UpdateOutputSpaceLabel();
        }

        private void SetDefaultOutputFromInput(string inputPath)
        {
            try
            {
                string dir = Path.GetDirectoryName(inputPath);
                string stem = Path.GetFileNameWithoutExtension(inputPath);
                if (!string.IsNullOrEmpty(dir) && !string.IsNullOrEmpty(stem))
                {
                    bool prevManual = _outputManuallyEdited;
                    _txtOutput.Text = Path.Combine(dir, stem + "-patched-" + _gpuMode + ".img");
                    _outputManuallyEdited = prevManual;
                }
            }
            catch { }
        }

        private void OnInputTextChanged(object sender, EventArgs e)
        {
            UpdateInputInfoLabel();
            UpdateOutputSpaceLabel();
        }

        private void OnOutputTextChanged(object sender, EventArgs e)
        {
            if (_txtOutput.Focused)
            {
                _outputManuallyEdited = true;
            }
            UpdateOutputSpaceLabel();
        }

        private void UpdateInputInfoLabel()
        {
            string p = _txtInput.Text.Trim();
            if (string.IsNullOrEmpty(p))
            {
                _lblInputInfo.Text = "Drag and drop a Classic Infinity 1.1 .img file anywhere on this window.";
                _lblInputInfo.ForeColor = Theme.TextMuted;
                return;
            }
            if (!File.Exists(p))
            {
                _lblInputInfo.Text = "File not found.";
                _lblInputInfo.ForeColor = Theme.Danger;
                return;
            }
            try
            {
                FileInfo fi = new FileInfo(p);
                double gib = fi.Length / 1073741824.0;
                _lblInputInfo.Text = string.Format("Found: {0:F2} GiB ({1:N0} bytes)", gib, fi.Length);
                _lblInputInfo.ForeColor = Theme.Success;
            }
            catch (Exception ex)
            {
                _lblInputInfo.Text = "Error reading file: " + ex.Message;
                _lblInputInfo.ForeColor = Theme.Danger;
            }
        }

        private void UpdateOutputSpaceLabel()
        {
            string outPath = _txtOutput.Text.Trim();
            if (string.IsNullOrEmpty(outPath))
            {
                _lblOutputInfo.Text = "";
                return;
            }
            try
            {
                string full = Path.GetFullPath(outPath);
                string root = Path.GetPathRoot(full);
                if (string.IsNullOrEmpty(root))
                {
                    _lblOutputInfo.Text = "";
                    return;
                }
                DriveInfo di = new DriveInfo(root);
                if (!di.IsReady)
                {
                    _lblOutputInfo.Text = "Target drive is not ready.";
                    _lblOutputInfo.ForeColor = Theme.Warning;
                    return;
                }

                double freeGiB = di.AvailableFreeSpace / 1073741824.0;
                string inPath = _txtInput.Text.Trim();
                if (!string.IsNullOrEmpty(inPath) && File.Exists(inPath))
                {
                    long needBytes = new FileInfo(inPath).Length + (512L * 1024L * 1024L);
                    double needGiB = needBytes / 1073741824.0;
                    if (di.AvailableFreeSpace < needBytes)
                    {
                        _lblOutputInfo.Text = string.Format("{0} has {1:F2} GiB free — needs at least {2:F2} GiB!", root, freeGiB, needGiB);
                        _lblOutputInfo.ForeColor = Theme.Danger;
                        return;
                    }
                    _lblOutputInfo.Text = string.Format("{0} has {1:F2} GiB free — OK (needs {2:F2} GiB)", root, freeGiB, needGiB);
                    _lblOutputInfo.ForeColor = Theme.Success;
                }
                else
                {
                    _lblOutputInfo.Text = string.Format("{0} has {1:F2} GiB free", root, freeGiB);
                    _lblOutputInfo.ForeColor = Theme.TextMuted;
                }
            }
            catch
            {
                _lblOutputInfo.Text = "";
            }
        }

        private void CheckWslAsync()
        {
            SafeInvoke(delegate
            {
                _wslBadge.Text = "Checking WSL2...";
                _wslBadge.ForeColor = Theme.TextMuted;
                _wslBadge.BackColor = Theme.CardBg;
                _btnInstallWsl.Visible = false;
                _btnRecheckWsl.Visible = false;
            });

            ThreadPool.QueueUserWorkItem(delegate
            {
                string distro;
                bool ok = ProbeWsl(out distro);
                SafeInvoke(delegate
                {
                    _wslReady = ok;
                    _wslDistro = distro;
                    if (ok)
                    {
                        _wslBadge.Text = "WSL2 Ready (" + distro + ")";
                        _wslBadge.ForeColor = Theme.Success;
                        _wslBadge.BackColor = Theme.SuccessBg;
                        _btnInstallWsl.Visible = false;
                        _btnRecheckWsl.Visible = false;
                    }
                    else
                    {
                        _wslBadge.Text = "WSL2 Not Installed";
                        _wslBadge.ForeColor = Theme.Warning;
                        _wslBadge.BackColor = Theme.WarningBg;
                        _btnInstallWsl.Visible = true;
                        _btnRecheckWsl.Visible = true;
                    }
                });
            });
        }

        private bool ProbeWsl(out string distroName)
        {
            distroName = "";
            try
            {
                string statusOut;
                int rc1 = RunQuickProcess("wsl.exe", "--status", true, out statusOut);
                if (rc1 != 0) return false;

                string listOut;
                int rc2 = RunQuickProcess("wsl.exe", "-l -q", true, out listOut);
                if (rc2 != 0) return false;

                string[] lines = listOut.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                for (int i = 0; i < lines.Length; i++)
                {
                    string name = lines[i].Replace("\0", "").Trim();
                    if (!string.IsNullOrEmpty(name))
                    {
                        distroName = name;
                        return true;
                    }
                }
            }
            catch { }
            return false;
        }

        private void OnInstallWslClick(object sender, EventArgs e)
        {
            DialogResult dr = MessageBox.Show(
                "This will open an elevated PowerShell window to run:\n\n    wsl --install -d Ubuntu\n\nAfter installation finishes, reboot your PC, open Ubuntu once to complete setup, and click Recheck.\n\nProceed?",
                "Install WSL2",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Question);
            if (dr != DialogResult.Yes) return;

            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "powershell.exe";
                psi.Arguments = "-NoExit -Command \"wsl --install -d Ubuntu\"";
                psi.Verb = "runas";
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                MessageBox.Show("Could not launch WSL2 installer:\n" + ex.Message, "Install WSL2", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        private void OnOpenFolderClick(object sender, EventArgs e)
        {
            string target = !string.IsNullOrEmpty(_lastSuccessOutput) ? _lastSuccessOutput : _txtOutput.Text.Trim();
            if (string.IsNullOrEmpty(target)) return;
            try
            {
                if (File.Exists(target))
                {
                    Process.Start("explorer.exe", "/select,\"" + target + "\"");
                }
                else
                {
                    string dir = Path.GetDirectoryName(target);
                    if (!string.IsNullOrEmpty(dir) && Directory.Exists(dir))
                    {
                        Process.Start("explorer.exe", "\"" + dir + "\"");
                    }
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show("Could not open folder:\n" + ex.Message, "Open Folder", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        private void OnCopyLogClick(object sender, EventArgs e)
        {
            try
            {
                if (_logBox.TextLength > 0)
                {
                    Clipboard.SetText(_logBox.Text);
                    SetStage("Log copied to clipboard.", _progressBar.Value, Theme.Accent);
                }
            }
            catch { }
        }

        private void OnCancelClick(object sender, EventArgs e)
        {
            if (!_isBusy) return;
            DialogResult dr = MessageBox.Show(
                "Cancel the running task?",
                "Cancel",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Question);
            if (dr != DialogResult.Yes) return;
            CancelActiveProcess();
        }

        private void CancelActiveProcess()
        {
            _cancelRequested = true;
            AppendLog("[WARN] Cancellation requested — stopping patcher cleanly...", Theme.Warning);
            SetStage("Cancelling...", _progressBar.Value, Theme.Warning);

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    string dummy;
                    RunQuickProcess("wsl.exe", "-u root -- pkill -TERM -f patch-piu-infinity.sh", true, out dummy);
                }
                catch { }

                Thread.Sleep(2500);
                Process p = null;
                lock (_procLock)
                {
                    p = _activeProc;
                }
                if (p != null)
                {
                    try
                    {
                        if (!p.HasExited) p.Kill();
                    }
                    catch { }
                }
            });
        }

        private void SetBusy(bool busy)
        {
            _isBusy = busy;
            _btnPatch.Enabled = !busy;
            _btnValidate.Enabled = !busy;
            _btnCancel.Enabled = busy;
            _txtInput.Enabled = !busy;
            _btnBrowseInput.Enabled = !busy;
            _txtOutput.Enabled = !busy;
            _btnBrowseOutput.Enabled = !busy;
            _cardNvOpen.Enabled = !busy;
            _cardNvLegacy.Enabled = !busy;
            _cardMesa.Enabled = !busy;
            UpdateGpuSelectionUi();
        }

        private void StartRun(bool dryRun)
        {
            if (_isBusy) return;

            bool isSelfTest = !string.IsNullOrEmpty(_selfTestClassicImg);
            if (!_wslReady && !isSelfTest)
            {
                MessageBox.Show(
                    "WSL2 with a Linux distribution is required before running the patcher.\n\nClick \"Install WSL2\" in the top-right corner to set it up.",
                    "WSL2 Required",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning);
                return;
            }

            string inPath = _txtInput.Text.Trim();
            string outPath = _txtOutput.Text.Trim();
            string nvRunPath = _txtNvRun.Text.Trim();
            string scriptPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "patch-piu-infinity.sh");

            if (!File.Exists(scriptPath))
            {
                if (!isSelfTest)
                    MessageBox.Show("Missing backend script:\n" + scriptPath, "Missing File", MessageBoxButtons.OK, MessageBoxIcon.Error);
                AppendLog("[ERR ] Missing backend script: " + scriptPath, Theme.Danger);
                return;
            }
            if (string.IsNullOrEmpty(inPath) || !File.Exists(inPath))
            {
                if (!isSelfTest)
                    MessageBox.Show("Please select a valid input .img file.", "Input Required", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            if (!dryRun)
            {
                if (string.IsNullOrEmpty(outPath))
                {
                    if (!isSelfTest)
                        MessageBox.Show("Please specify an output .img path.", "Output Required", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
                if (string.Equals(Path.GetFullPath(inPath), Path.GetFullPath(outPath), StringComparison.OrdinalIgnoreCase))
                {
                    if (!isSelfTest)
                        MessageBox.Show("Output path cannot be the same as the input image.", "Invalid Output Path", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return;
                }
                if (_gpuMode != "mesa" && !string.IsNullOrEmpty(nvRunPath) && !File.Exists(nvRunPath))
                {
                    if (!isSelfTest)
                        MessageBox.Show("Local NVIDIA installer file not found:\n" + nvRunPath, "Invalid File", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return;
                }
            }

            _cancelRequested = false;
            _lastExitCode = -1;
            _logBuffer.Clear();
            _logBox.Clear();
            _btnOpenFolder.Enabled = false;
            _runDoneEvent.Reset();
            SetBusy(true);
            SetStage(dryRun ? "Validating input image..." : "Starting patcher...", 2, Theme.Accent);

            string gpu = _gpuMode;
            ThreadPool.QueueUserWorkItem(delegate
            {
                int exitCode = 1;
                try
                {
                    string wslScript = ToWslPath(scriptPath);
                    string wslIn = ToWslPath(inPath);
                    string wslOut = string.IsNullOrEmpty(outPath) ? "" : ToWslPath(outPath);
                    string wslNvRun = (_gpuMode != "mesa" && !string.IsNullOrEmpty(nvRunPath)) ? ToWslPath(nvRunPath) : "";

                    StringBuilder args = new StringBuilder();
                    args.Append("-u root -- bash ");
                    args.Append(EscapeArg(wslScript));
                    args.Append(" --input ");
                    args.Append(EscapeArg(wslIn));
                    if (!string.IsNullOrEmpty(wslOut))
                    {
                        args.Append(" --output ");
                        args.Append(EscapeArg(wslOut));
                    }
                    args.Append(" --gpu ");
                    args.Append(EscapeArg(gpu));
                    if (!string.IsNullOrEmpty(wslNvRun))
                    {
                        args.Append(" --nvidia-run ");
                        args.Append(EscapeArg(wslNvRun));
                    }
                    if (dryRun)
                    {
                        args.Append(" --dry-run");
                    }
                    else
                    {
                        args.Append(" --auto-deps");
                    }

                    ProcessStartInfo psi = new ProcessStartInfo();
                    psi.FileName = "wsl.exe";
                    psi.Arguments = args.ToString();
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.RedirectStandardOutput = true;
                    psi.RedirectStandardError = true;
                    psi.StandardOutputEncoding = Encoding.UTF8;
                    psi.StandardErrorEncoding = Encoding.UTF8;
                    psi.EnvironmentVariables["WSL_UTF8"] = "1";

                    Process proc = new Process();
                    proc.StartInfo = psi;
                    proc.EnableRaisingEvents = true;

                    proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs ev)
                    {
                        if (ev.Data != null) HandleBackendLine(ev.Data);
                    };
                    proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs ev)
                    {
                        if (ev.Data != null) HandleBackendLine(ev.Data);
                    };

                    lock (_procLock) { _activeProc = proc; }
                    proc.Start();
                    proc.BeginOutputReadLine();
                    proc.BeginErrorReadLine();
                    proc.WaitForExit();
                    exitCode = proc.ExitCode;
                    lock (_procLock) { _activeProc = null; }
                    proc.Dispose();
                }
                catch (Exception ex)
                {
                    HandleBackendLine("[ERR ] " + ex.Message);
                    exitCode = 1;
                }

                _lastExitCode = exitCode;

                SafeInvoke(delegate
                {
                    SetBusy(false);
                    if (_cancelRequested)
                    {
                        SetStage("Cancelled.", _progressBar.Value, Theme.Warning);
                    }
                    else if (exitCode == 0)
                    {
                        SetStage(dryRun ? "Validation passed — ready to patch!" : "Patch complete!", 100, Theme.Success);
                        if (!dryRun)
                        {
                            _lastSuccessOutput = outPath;
                            _btnOpenFolder.Enabled = true;
                            if (!isSelfTest)
                            {
                                string secNote = gpu != "mesa"
                                    ? "\n\nIMPORTANT: Disable UEFI Secure Boot in BIOS for NVIDIA kernel modules."
                                    : "";
                                MessageBox.Show(
                                    "Patched image created successfully!\n\nOutput:\n" + outPath +
                                    "\n\nGPU Profile: " + gpu +
                                    "\n\nFlash it to a 40+ GB SSD/HDD with Rufus, BalenaEtcher, or dd." + secNote,
                                    "Success",
                                    MessageBoxButtons.OK,
                                    MessageBoxIcon.Information);
                            }
                        }
                    }
                    else
                    {
                        SetStage(dryRun ? "Validation failed (see log)." : "Patching failed (exit code " + exitCode + ").", _progressBar.Value, Theme.Danger);
                    }
                    _runDoneEvent.Set();
                });
            });
        }

        private void HandleBackendLine(string rawLine)
        {
            string line = AnsiRegex.Replace(rawLine, "");
            lock (_logBuffer)
            {
                _logBuffer.AppendLine(line);
            }

            Color col = Theme.TextPrimary;
            if (line.IndexOf("[ OK ]", StringComparison.Ordinal) >= 0 || line.IndexOf("SUCCESS!", StringComparison.Ordinal) >= 0 || line.IndexOf("DRY RUN COMPLETE", StringComparison.Ordinal) >= 0)
                col = Theme.Success;
            else if (line.IndexOf("[ERR ]", StringComparison.Ordinal) >= 0 || line.IndexOf("[ERROR]", StringComparison.Ordinal) >= 0)
                col = Theme.Danger;
            else if (line.IndexOf("[WARN]", StringComparison.Ordinal) >= 0)
                col = Theme.Warning;
            else if (line.IndexOf("[INFO]", StringComparison.Ordinal) >= 0)
                col = Theme.InfoCyan;

            int newPct = -1;
            string newStage = null;

            if (line.Contains("Checking host dependencies"))         { newPct = 5;  newStage = "Checking host dependencies..."; }
            else if (line.Contains("Validating input image"))        { newPct = 12; newStage = "Validating input image..."; }
            else if (line.Contains("Extracting sector 56"))          { newPct = 18; newStage = "Step 1/7: Extracting sector 56..."; }
            else if (line.Contains("Running debootstrap"))           { newPct = 25; newStage = "Step 2/7: Running debootstrap (Debian 12)..."; }
            else if (line.Contains("Installing Linux 6.1 kernel"))   { newPct = 45; newStage = "Step 2/7: Installing Linux 6.1 kernel & packages..."; }
            else if (line.Contains("Downloading NVIDIA driver"))     { newPct = 55; newStage = "Step 3/7: Downloading NVIDIA driver..."; }
            else if (line.Contains("Installing NVIDIA"))             { newPct = 62; newStage = "Step 3/7: Installing NVIDIA driver & 32-bit GLX..."; }
            else if (line.Contains("Installing AMD / Intel Mesa"))   { newPct = 62; newStage = "Step 3/7: Installing AMD / Intel Mesa drivers..."; }
            else if (line.Contains("Compiling 32-bit hooks"))        { newPct = 74; newStage = "Step 4/7: Compiling 32-bit compatibility hooks..."; }
            else if (line.Contains("Extracting original game files")){ newPct = 80; newStage = "Step 5/7: Extracting game files & legacy libs..."; }
            else if (line.Contains("Copying input image"))           { newPct = 88; newStage = "Step 6/7: Copying input image (sparse)..."; }
            else if (line.Contains("Converting MBR to GPT"))         { newPct = 91; newStage = "Step 6/7: Converting MBR to GPT..."; }
            else if (line.Contains("Writing modernized Debian 12"))  { newPct = 93; newStage = "Step 7/7: Writing modernized system partition..."; }
            else if (line.Contains("Installing dual GRUB2"))         { newPct = 96; newStage = "Step 7/7: Installing dual BIOS + UEFI GRUB2..."; }
            else if (line.Contains("Running final filesystem"))      { newPct = 98; newStage = "Finalizing & verifying image..."; }
            else if (line.Contains("DRY RUN COMPLETE") || line.Contains("SUCCESS!")) { newPct = 100; }

            SafeInvoke(delegate
            {
                AppendLog(line, col);
                if (newStage != null && newPct >= 0)
                {
                    SetStage(newStage, newPct, Theme.Accent);
                }
                else if (newPct == 100)
                {
                    _progressBar.Value = 100;
                    _lblPercent.Text = "100%";
                }
            });
        }

        private void AppendLog(string text, Color color)
        {
            if (_logBox.IsDisposed) return;
            _logBox.SelectionStart = _logBox.TextLength;
            _logBox.SelectionLength = 0;
            _logBox.SelectionColor = color;
            _logBox.AppendText(text + Environment.NewLine);
            _logBox.SelectionColor = _logBox.ForeColor;
            _logBox.ScrollToCaret();
        }

        private void SetStage(string stage, int percent, Color barColor)
        {
            _lblStage.Text = stage;
            _progressBar.BarColor = barColor;
            _progressBar.Value = percent;
            _lblPercent.Text = percent + "%";
        }

        private string ToWslPath(string winPath)
        {
            string full = Path.GetFullPath(winPath).Replace('\\', '/');
            string output;
            int rc = RunQuickProcess("wsl.exe", "-u root -- wslpath -a " + EscapeArg(full), true, out output);
            if (rc != 0 || string.IsNullOrEmpty(output))
            {
                throw new InvalidOperationException("wslpath failed for: " + full);
            }
            string[] lines = output.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            return lines.Length > 0 ? lines[0].Trim() : output.Trim();
        }

        private static int RunQuickProcess(string fileName, string arguments, bool utf16Safe, out string stdout)
        {
            stdout = "";
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = fileName;
            psi.Arguments = arguments;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;
            if (utf16Safe)
            {
                psi.EnvironmentVariables["WSL_UTF8"] = "1";
            }

            using (Process p = Process.Start(psi))
            {
                string so = p.StandardOutput.ReadToEnd();
                p.StandardError.ReadToEnd();
                p.WaitForExit();
                stdout = so.Replace("\0", "");
                return p.ExitCode;
            }
        }

        private static string EscapeArg(string arg)
        {
            if (arg == null) return "\"\"";
            bool needsQuotes = arg.Length == 0 || arg.IndexOfAny(new char[] { ' ', '\t', '"', '\n', '\r' }) >= 0;
            if (!needsQuotes) return arg;
            StringBuilder sb = new StringBuilder();
            sb.Append('"');
            int backslashes = 0;
            for (int i = 0; i < arg.Length; i++)
            {
                char c = arg[i];
                if (c == '\\')
                {
                    backslashes++;
                }
                else if (c == '"')
                {
                    sb.Append('\\', backslashes * 2 + 1);
                    sb.Append('"');
                    backslashes = 0;
                }
                else
                {
                    if (backslashes > 0)
                    {
                        sb.Append('\\', backslashes);
                        backslashes = 0;
                    }
                    sb.Append(c);
                }
            }
            if (backslashes > 0) sb.Append('\\', backslashes * 2);
            sb.Append('"');
            return sb.ToString();
        }

        private void SafeInvoke(MethodInvoker action)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try
            {
                if (InvokeRequired) BeginInvoke(action);
                else action();
            }
            catch { }
        }

        // ---- Automated GUI Self-Test Mode ----
        private void RunSelfTest()
        {
            StringBuilder report = new StringBuilder();
            bool allOk = true;
            try
            {
                string distro;
                bool wslOk = ProbeWsl(out distro);
                SafeInvoke(delegate
                {
                    _wslReady = wslOk;
                    _wslDistro = distro;
                    _wslBadge.Text = wslOk ? ("WSL2 Ready (" + distro + ")") : "WSL2 Not Installed";
                });
                report.AppendLine("WSL_READY=" + wslOk + " DISTRO=" + distro);
                if (!wslOk) allOk = false;

                // Test 1: Classic dry-run
                Invoke((MethodInvoker)delegate { SetInputImage(_selfTestClassicImg); });
                Invoke((MethodInvoker)delegate { StartRun(true); });
                _runDoneEvent.WaitOne(TimeSpan.FromSeconds(60));
                int rc1 = _lastExitCode;
                string log1;
                lock (_logBuffer) { log1 = _logBuffer.ToString(); }
                int prog1 = 0;
                Invoke((MethodInvoker)delegate { prog1 = _progressBar.Value; });
                bool t1Ok = (rc1 == 0) && log1.Contains("DRY RUN COMPLETE") && !log1.Contains("\x1B[") && (prog1 == 100);
                report.AppendLine("CLASSIC_DRYRUN_RC=" + rc1 + " OK=" + t1Ok + " PROGRESS=" + prog1);
                if (!t1Ok)
                {
                    allOk = false;
                    report.AppendLine("--- CLASSIC LOG ---");
                    report.AppendLine(log1);
                }

                // Test 2: Invalid/truncated image dry-run (must reject cleanly)
                Invoke((MethodInvoker)delegate { SetInputImage(_selfTestInvalidImg); });
                Invoke((MethodInvoker)delegate { StartRun(true); });
                _runDoneEvent.WaitOne(TimeSpan.FromSeconds(60));
                int rc2 = _lastExitCode;
                string log2;
                lock (_logBuffer) { log2 = _logBuffer.ToString(); }
                bool t2Ok = (rc2 != 0) && log2.Contains("truncated partition") && !log2.Contains("\x1B[");
                report.AppendLine("INVALID_DRYRUN_RC=" + rc2 + " OK=" + t2Ok);
                if (!t2Ok)
                {
                    allOk = false;
                    report.AppendLine("--- INVALID LOG ---");
                    report.AppendLine(log2);
                }

                report.AppendLine("OVERALL=" + (allOk ? "PASS" : "FAIL"));
            }
            catch (Exception ex)
            {
                allOk = false;
                report.AppendLine("EXCEPTION=" + ex.Message);
                report.AppendLine("OVERALL=FAIL");
            }

            if (!string.IsNullOrEmpty(_selfTestOutFile))
            {
                try { File.WriteAllText(_selfTestOutFile, report.ToString(), Encoding.UTF8); } catch { }
            }

            Environment.ExitCode = allOk ? 0 : 1;
            SafeInvoke(delegate { Close(); });
        }
    }

    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            string initialImg = "";
            string stClassic = null;
            string stInvalid = null;
            string stOut = null;

            for (int i = 0; i < args.Length; i++)
            {
                if (args[i] == "--self-test" && i + 2 < args.Length)
                {
                    stClassic = args[i + 1];
                    stInvalid = args[i + 2];
                    i += 2;
                }
                else if (args[i] == "--self-test-out" && i + 1 < args.Length)
                {
                    stOut = args[i + 1];
                    i += 1;
                }
                else if (string.IsNullOrEmpty(initialImg) && !args[i].StartsWith("--"))
                {
                    initialImg = args[i];
                }
            }

            MainForm form = new MainForm(initialImg, stClassic, stInvalid, stOut);
            Application.Run(form);
        }
    }
}
