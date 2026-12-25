//! Hyprland's `hyprland-dialog` command, answered in the pill.
//! Hyprland reads the chosen button from stdout and kills this process to
//! withdraw the question; the closed socket then removes it from the pill.
use crate::util::*;
use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use std::{
    io::{BufRead, BufReader, Write},
    os::unix::{net::UnixStream, process::CommandExt},
    time::Duration,
};
const FALLBACK: &str = "/usr/bin/hyprland-dialog";
const WAIT: &str = "Wait";

struct Dialog {
    title: String,
    body: String,
    unresponsive_app: String,
    buttons: Vec<String>,
    dismiss_answer: String,
}
impl Dialog {
    fn parse(args: &[String]) -> Result<Self> {
        let [title_flag, title, text_flag, text, buttons_flag, buttons] = args else {
            bail!("Unsupported dialog arguments");
        };
        if [title_flag, text_flag, buttons_flag] != ["--title", "--text", "--buttons"] {
            bail!("Unsupported dialog arguments");
        }
        let buttons = buttons.split(';').map(str::to_owned).collect();
        let unresponsive =
            regex::Regex::new(r"(?s)^An application (.*) - (.*) is not responding\.\n")?;
        Ok(match unresponsive.captures(text) {
            Some(found) => Self {
                title: title.clone(),
                body: found[1].into(),
                unresponsive_app: found[2].into(),
                buttons,
                dismiss_answer: WAIT.into(),
            },
            None => Self {
                title: title.clone(),
                body: text.replace("<b>", "").replace("</b>", ""),
                unresponsive_app: String::new(),
                buttons,
                dismiss_answer: String::new(),
            },
        })
    }
    fn ask(&self) -> Result<String> {
        let mut socket = UnixStream::connect(runtime()?.join("dotfiles-dialog-shell.sock"))?;
        socket.set_read_timeout(Some(Duration::from_secs(2)))?;
        let request = json!({
            "title": self.title,
            "body": self.body,
            "unresponsiveApp": self.unresponsive_app,
            "buttons": self.buttons,
            "dismissAnswer": self.dismiss_answer,
        });
        writeln!(socket, "{request}")?;
        let mut lines = BufReader::new(socket.try_clone()?).lines();
        let mut reply = || -> Result<Value> {
            let line = lines.next().context("The pill closed the dialog")??;
            Ok(serde_json::from_str(&line)?)
        };
        if reply()? != json!({"accepted": true}) {
            bail!("The pill rejected the dialog");
        }
        socket.set_read_timeout(None)?;
        let answer = reply()?;
        Ok(answer["answer"]
            .as_str()
            .context("Invalid dialog answer")?
            .into())
    }
}
pub fn main(args: &[String]) -> Result<()> {
    match Dialog::parse(args).and_then(|dialog| dialog.ask()) {
        Ok(answer) => {
            println!("{answer}");
            Ok(())
        }
        Err(error) => {
            eprintln!("Opening the standalone dialog: {error:#}");
            Err(command(&[FALLBACK]).args(args).exec().into())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(title: &str, text: &str, buttons: &str) -> Dialog {
        Dialog::parse(&["--title", title, "--text", text, "--buttons", buttons].map(String::from))
            .unwrap()
    }

    #[test]
    fn unresponsive_app_is_split_from_a_window_title_with_separators() {
        let dialog = parse(
            "Application Not Responding",
            "An application X (formerly Клауд) @ Artem (2) - chat - org.telegram.desktop is not responding.\nWhat do you want to do with it?",
            "Terminate;Wait",
        );
        assert_eq!(dialog.body, "X (formerly Клауд) @ Artem (2) - chat");
        assert_eq!(dialog.unresponsive_app, "org.telegram.desktop");
        assert_eq!(dialog.buttons, ["Terminate", "Wait"]);
        assert_eq!(dialog.dismiss_answer, "Wait");
    }

    #[test]
    fn other_dialogs_keep_their_text_and_dismiss_without_an_answer() {
        let dialog = parse(
            "Permission request",
            "An application <b>grim</b> is trying to capture your screen.\n\nDo you want to allow it to?",
            "Deny;Allow",
        );
        assert_eq!(
            dialog.body,
            "An application grim is trying to capture your screen.\n\nDo you want to allow it to?"
        );
        assert_eq!(dialog.unresponsive_app, "");
        assert_eq!(dialog.dismiss_answer, "");
    }

    #[test]
    fn unknown_arguments_are_left_to_the_standalone_dialog() {
        assert!(Dialog::parse(&["--help".into()]).is_err());
    }
}
