using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Dict = System.Collections.Generic.Dictionary<string, object>;
using F = System.Windows.Forms;

namespace Zhidi {
public partial class MainWindow {
    string accountName = "", accountId = "";
    Window accountWindow;
    TextBox recoveryField;
    Panel recoveryBox;
    readonly Dictionary<string, Window> activeRequests = new Dictionary<string, Window>();

    void OpenAccount() {
        if (!ready) {
            message.Text = L.T("正在启动，请稍候", "Starting, please wait");
            return;
        }
        if (accountWindow != null) {
            accountWindow.Activate();
            return;
        }
        bool hasAccount = accountName.Length > 0 && accountId.Length > 0;
        accountWindow = Dialog(L.T("我的账号", "My account"), 446, hasAccount ? 430 : 390);
        accountWindow.MaxHeight = SystemParameters.WorkArea.Height - 20;
        var panel = new StackPanel { Margin = new Thickness(24, 20, 24, 20) };
        accountWindow.Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        recoveryField = null;
        recoveryBox = null;

        if (!hasAccount) {
            Append(panel, LabelText(L.T("创建或恢复账号", "Create or restore account"), 20, Ink, true));
            var intro = LabelText(L.T("账号用于和亲友互传。自己的设备可以直接配对。",
                                      "An account is used for transfers with friends. Pair your own devices directly."), 13, Muted);
            intro.TextWrapping = TextWrapping.Wrap;
            Append(panel, intro, 6);

            Append(panel, LabelText(L.T("昵称", "Nickname"), 13, Ink, true), 16);
            var nameField = new TextBox { MaxLength = 24, Padding = new Thickness(10, 7, 10, 7), FontSize = 14 };
            Append(panel, nameField, 6);

            var restoreLabel = LabelText(L.T("本人恢复码", "Recovery code"), 13, Ink, true);
            var restoreField = new PasswordBox { Padding = new Thickness(10, 7, 10, 7), FontSize = 14 };
            var restorePanel = new StackPanel { Visibility = Visibility.Collapsed };
            Append(restorePanel, restoreLabel, 12);
            Append(restorePanel, restoreField, 6);
            Append(panel, restorePanel, 0);

            bool restoreMode = false;
            Button submit = null;
            Button toggle = null;
            submit = ActionButton(L.T("创建账号", "Create account"), () => {
                string n = nameField.Text.Trim();
                string r = restoreMode ? restoreField.Password.Trim() : "";
                if (n.Length == 0) { nameField.Focus(); return; }
                if (restoreMode && r.Length == 0) { restoreField.Focus(); return; }
                Post(new { cmd = "account", name = n, recovery = r });
                accountWindow.Close();
            }, true);
            submit.IsDefault = true;
            Append(panel, submit, 18);

            toggle = ActionButton(L.T("用本人恢复码登录", "Sign in with recovery code"), () => {
                restoreMode = !restoreMode;
                restorePanel.Visibility = restoreMode ? Visibility.Visible : Visibility.Collapsed;
                submit.Content = restoreMode ? L.T("恢复账号", "Restore account") : L.T("创建账号", "Create account");
                toggle.Content = restoreMode ? L.T("使用新账号", "Use a new account") : L.T("用本人恢复码登录", "Sign in with recovery code");
            });
            Append(panel, toggle, 10);
        } else {
            Append(panel, LabelText(accountName, 22, Ink, true));
            string shortId = accountId.Length > 12 ? accountId.Substring(0, 12) : accountId;
            Append(panel, LabelText(L.T("账号 ID  ", "Account ID  ") + shortId, 13, Muted), 4);

            var inviteBtn = ActionButton(L.T("邀请或添加亲友", "Invite or add a friend"), () => {
                accountWindow.Close();
                OpenPair(true);
            }, true);
            Append(panel, inviteBtn, 16);

            var note = LabelText(L.T("恢复码能在其他设备恢复账号身份。联系人按设备保存，不随账号同步。只给亲友发送一次性邀请码。",
                                     "The recovery code restores your account on another device. Contacts stay on this device. Only send one-time invitations to people you trust."),
                                 12, Muted);
            note.TextWrapping = TextWrapping.Wrap;
            note.LineHeight = 19;
            Append(panel, note, 14);

            recoveryBox = new StackPanel { Visibility = Visibility.Collapsed };
            var warn = LabelText(L.T("请私下保存，切勿转发给任何人。", "Keep it private and never forward it."), 12, "#C9352B", true);
            Append(recoveryBox, warn, 10);
            recoveryField = new TextBox {
                IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
                FontFamily = new FontFamily("Consolas"), FontSize = 12,
                Padding = new Thickness(9, 7, 9, 7), Background = Brush("#FFFFFF")
            };
            Append(recoveryBox, recoveryField, 6);
            Append(recoveryBox, ActionButton(L.T("复制恢复码", "Copy recovery code"), () => {
                if (!String.IsNullOrEmpty(recoveryField.Text)) {
                    Clipboard.SetText(recoveryField.Text);
                    Notify(L.T("恢复码已复制，请妥善保存", "Recovery code copied"));
                }
            }), 8);

            bool showing = false;
            Button showBtn = null;
            showBtn = ActionButton(L.T("查看本人恢复码", "Show my recovery code"), () => {
                showing = !showing;
                recoveryBox.Visibility = showing ? Visibility.Visible : Visibility.Collapsed;
                showBtn.Content = showing ? L.T("隐藏恢复码", "Hide recovery code") : L.T("查看本人恢复码", "Show my recovery code");
                if (showing && String.IsNullOrEmpty(recoveryField.Text)) {
                    recoveryField.Text = L.T("正在读取…", "Loading…");
                    Post(new { cmd = "recovery" });
                }
            });
            Append(panel, showBtn, 14);
            Append(panel, recoveryBox, 0);
        }

        accountWindow.Closed += (s, e) => {
            accountWindow = null;
            recoveryField = null;
            recoveryBox = null;
        };
        accountWindow.ShowDialog();
    }

    void ShowRecovery(string value) {
        if (recoveryField != null) recoveryField.Text = value;
    }

    void HandleRequest(Dict e) {
        string reqId = TextValue(e, "request");
        string who = TextValue(e, "account");
        string whoId = TextValue(e, "accountId");
        string shortId = whoId.Length > 12 ? whoId.Substring(0, 12) : whoId;
        bool isFile = TextValue(e, "kind") == "file";
        string fileName = TextValue(e, "name");
        long size = NumberValue(e, "size");

        string title = isFile
            ? who + L.T(" 发来文件", " sent a file")
            : who + L.T(" 请求成为亲友", " wants to be your friend");
        if (!IsVisible && tray != null)
            tray.ShowBalloonTip(3500, L.T("直递确认", "Zhidi confirmation"), title, F.ToolTipIcon.Info);

        var w = new Window {
            Title = L.T("直递确认", "Zhidi confirmation"),
            Background = Brush("#F4F5F9"),
            Width = 420,
            Height = isFile ? 255 : 230,
            ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Topmost = true,
            FontFamily = FontFamily,
            FontSize = 14
        };
        var panel = new StackPanel { Margin = new Thickness(24, 20, 24, 20) };
        w.Content = panel;
        Append(panel, LabelText(title, 18, Ink, true));
        Append(panel, LabelText("ID " + shortId, 12, Muted), 4);
        string detail = isFile
            ? fileName + "\n" + FileSize(size)
            : L.T("添加后，对方每次发送文件仍需你确认。", "You will approve each incoming transfer.");
        var desc = LabelText(detail, 14, Ink);
        desc.TextWrapping = TextWrapping.Wrap;
        desc.LineHeight = 21;
        Append(panel, desc, 14);

        bool decided = false;
        Action<bool> sendDecision = accepted => {
            if (decided) return;
            decided = true;
            activeRequests.Remove(reqId);
            Post(new { cmd = "decide", request = reqId, accept = accepted });
            w.Close();
        };

        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        var rejectBtn = ActionButton(L.T("拒绝", "Decline"), () => sendDecision(false));
        var acceptBtn = ActionButton(isFile ? L.T("接收", "Receive") : L.T("同意", "Accept"), () => sendDecision(true), true);
        acceptBtn.Margin = new Thickness(10, 0, 0, 0);
        acceptBtn.IsDefault = true;
        row.Children.Add(rejectBtn);
        row.Children.Add(acceptBtn);
        Append(panel, row, 22);

        w.Closed += (s, ev) => {
            if (!decided) {
                decided = true;
                activeRequests.Remove(reqId);
                Post(new { cmd = "decide", request = reqId, accept = false });
            }
        };
        activeRequests[reqId] = w;
        w.Show();
        w.Activate();
    }

    void DismissRequest(string reqId) {
        Window w;
        if (activeRequests.TryGetValue(reqId, out w)) {
            activeRequests.Remove(reqId);
            try { w.Close(); } catch { }
        }
    }
}
}
