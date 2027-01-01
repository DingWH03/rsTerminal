//! Regression tests for terminal output parsing, wrapping, resize and shell integration.

use super::{TermEvent, Terminal};
use crate::screen::{AutoColor, Cell, Color};

fn row_plaintext(term: &Terminal, row: usize) -> String {
    term.screen.cells[row]
        .iter()
        .map(|c| c.ch)
        .collect::<String>()
        .trim_end()
        .to_string()
}

#[test]
fn utf8_chinese_filename_is_preserved() {
    let mut term = Terminal::new(1, 20);
    term.write("文件.txt".as_bytes());
    let row: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        row.contains('文'),
        "expected Chinese chars in buffer, got {row:?}"
    );
    assert!(row.contains('件'));
}

#[test]
fn wide_char_uses_two_columns() {
    let mut term = Terminal::new(1, 12);
    term.write("文件".as_bytes());
    assert_eq!(term.screen.cells[0][0].ch, '文');
    assert!(term.screen.cells[0][1].wide_continuation());
    assert_eq!(term.screen.cells[0][2].ch, '件');
    assert!(term.screen.cells[0][3].wide_continuation());
    assert_eq!(term.screen.cursor_x, 4);
}

#[test]
fn utf8_prompt_symbol_is_preserved() {
    let mut term = Terminal::new(1, 40);
    term.write(b"hi \xc2\xbb ");
    let chars: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(chars.contains('\u{bb}'));
}

#[test]
fn zsh_prompt_and_typed_char_visible() {
    let prompt = b"%                                                                                                                      \r \r\r\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~/project\x1b[00m \x1b[33m(master) \x1b[00m\x1b[00m\xc2\xbb \x1b[?2004h";
    let typed = b"a\x08\x08\x1b[31ma\x1b[39m";
    let mut term = Terminal::new(24, 120);
    term.write(prompt);
    term.write(typed);
    let cy = term.screen.cursor_y;
    let line = row_plaintext(&term, cy);
    assert!(
        line.contains("dwh"),
        "prompt text missing on cursor row: {line:?}"
    );
    assert!(
        line.contains('a'),
        "typed char missing on cursor row: {line:?}"
    );
}

#[test]
fn prompt_visible_after_full_screen_ls_output() {
    let prompt = b"\r\n%                                                                                                                      \r \r\r\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~/project\x1b[00m \x1b[33m(master) \x1b[00m\x1b[00m\xc2\xbb \x1b[?2004h";
    let mut body = String::new();
    for i in 0..34 {
        body.push_str(&format!("line{i:03} file.txt\n"));
    }
    let mut term = Terminal::new(35, 100);
    term.write(body.as_bytes());
    term.write(prompt);
    let cy = term.screen.cursor_y;
    let line = row_plaintext(&term, cy);
    assert!(
        line.contains("dwh"),
        "cursor row {cy} should have prompt, got {line:?}"
    );
    // Also check any row has prompt
    let any: bool = term
        .screen
        .cells
        .iter()
        .any(|row| row.iter().any(|c| c.ch == 'd' || c.ch == '@'));
    assert!(any, "no prompt chars anywhere on screen");
}

#[test]
fn backspace_moves_cursor_without_erasing() {
    let mut term = Terminal::new(1, 20);
    term.write(b"abc");
    term.write(&[0x08]);
    assert_eq!(term.screen.cursor_x, 2);
    let row: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert_eq!(row.chars().filter(|c| *c != ' ').collect::<String>(), "abc");
}

#[test]
fn del_erases_cell_before_cursor() {
    let mut term = Terminal::new(1, 20);
    term.write(b"abc");
    term.write(&[0x7f]);
    let row: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert_eq!(row.chars().filter(|c| *c != ' ').collect::<String>(), "ab");
}

#[test]
fn del_erases_wide_character_before_cursor() {
    let mut term = Terminal::new(1, 20);
    term.write("a中".as_bytes());
    term.write(&[0x7f]);
    assert_eq!(row_plaintext(&term, 0), "a");
    assert_eq!(term.screen.cursor_x, 1);
    assert!(!term.screen.cells[0][1].wide_continuation());
}

#[test]
fn cub_per_column_over_cjk_preserves_prompt() {
    let mut term = Terminal::new(1, 40);
    term.write(b"PROMPT> ");
    term.write("中".as_bytes());
    // A single-column CUB repeated over a wide glyph must advance one display
    // column per sequence instead of snapping past the whole glyph twice.
    term.write(b"\x1b[D\x1b[D\x1b[K");
    assert_eq!(row_plaintext(&term, 0), "PROMPT>");
    assert_eq!(term.screen.cells[0][7].ch, ' ');
    assert_eq!(term.screen.cursor_x, 8);

    term.write("中文".as_bytes());
    term.write(b"\x1b[D\x1b[D\x1b[K");
    assert_eq!(row_plaintext(&term, 0), "PROMPT> 中");
    assert_eq!(term.screen.cursor_x, 10);
}

#[test]
fn cuf_per_column_over_cjk_moves_one_display_column() {
    let mut term = Terminal::new(1, 20);
    term.write("中".as_bytes());
    term.write(b"\r\x1b[2C");
    assert_eq!(term.screen.cursor_x, 2);
    term.write(b"\r\x1b[C");
    assert_eq!(term.screen.cursor_x, 1);
    term.write(b"\x1b[C");
    assert_eq!(term.screen.cursor_x, 2);
}

#[test]
fn alternate_screen_1049_save_restore() {
    let mut term = Terminal::new(5, 40);
    term.write(b"saved");
    term.write(b"\x1b[?1049h");
    assert!(term.screen.in_alternate_screen());
    assert_eq!(term.screen.cells[0][0].ch, ' ');
    term.write(b"vim\x1b[?1049l");
    assert!(!term.screen.in_alternate_screen());
    let row: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(row.contains('s'), "main screen should be restored: {row:?}");
}

#[test]
fn vim_smcup_sequence_paints_on_alternate() {
    let mut term = Terminal::new(24, 80);
    term.write(b"prompt> ");
    // xterm smcup + stack save + clear + home (typical vim/less entry)
    term.write(b"\x1b[?1049h\x1b[22;0;0t\x1b[2J\x1b[H");
    assert!(term.screen.in_alternate_screen());
    term.write(b"~");
    assert_eq!(term.screen.cells[0][0].ch, '~');
    term.write(b"\x1b[?1049l");
    assert!(!term.screen.in_alternate_screen());
    let row: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        row.contains('p'),
        "main prompt should return after vim: {row:?}"
    );
}

#[test]
fn csi_esc_aborts_incomplete_sequence_before_1049h() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1b[3;1\x1b[?1049h\x1b[2J\x1b[HOK");
    assert!(
        term.screen.in_alternate_screen(),
        "1049h must work after aborted CSI"
    );
    assert_eq!(term.screen.cells[0][0].ch, 'O');
}

#[test]
fn dcs_st_terminator_unblocks_alternate_screen() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1bP+q436f\x1b\\\x1b[?1049h\x1b[2J\x1b[Hvim");
    assert!(term.screen.in_alternate_screen());
    assert_eq!(term.screen.cells[0][0].ch, 'v');
}

#[test]
fn xtgettcap_co_reply_then_smcup() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1bP+q436f\x1b\\");
    let pending = term.drain_pending();
    assert_eq!(pending.len(), 1);
    let TermEvent::Response(bytes) = pending[0].clone() else {
        panic!("expected xtgettcap response");
    };
    assert!(bytes.starts_with(b"\x1bP1+r436f=323536"));
    assert!(bytes.ends_with(b"\x1b\\"));
    term.write(b"\x1b[?1049h\x1b[2J\x1b[H~");
    assert!(term.screen.in_alternate_screen());
    assert_eq!(term.screen.cells[0][0].ch, '~');
}

#[test]
fn vim_startup_ignores_private_dcs_and_answers_secondary_da() {
    let mut term = Terminal::new(24, 80);
    // Relevant subset of vim 8.2 startup output captured from a remote PTY.
    term.write(
        b"\x1b[?1049h\x1b[>4;2m\x1b[?1h\x1b=\x1b[?2004h\x1b[?1004h\x1b[1;24r          \x1b[?12h\x1b[?12l\x1b[27m\x1b[m\x1b[H\x1b[2J\x1b[?25l          \x1b[2;1H~\x1b[6n\x1bPzz\x1b\\\x1b[0%m\x1b[6n          \x1b[>c\x1b]10;?\x07\x1b]11;?\x07",
    );
    let responses: Vec<String> = term
        .drain_pending()
        .into_iter()
        .filter_map(|event| match event {
            TermEvent::Response(bytes) => Some(String::from_utf8_lossy(&bytes).into_owned()),
            _ => None,
        })
        .collect();
    assert!(
        !responses
            .iter()
            .any(|response| response.starts_with("\x1bP0+r")),
        "private DCS probe must not receive an XTGETTCAP reply: {responses:?}"
    );
    assert!(
        responses
            .iter()
            .any(|response| response.starts_with("\x1b[>")),
        "secondary DA query must receive a secondary DA reply: {responses:?}"
    );
    assert!(
        responses
            .iter()
            .any(|response| response.starts_with("\x1b[2;2R")),
        "cursor position query must be answered: {responses:?}"
    );
}

#[test]
fn osc_titles_and_vscode_shell_integration() {
    let mut term = Terminal::new(4, 20);
    term.write(b"\x1b]0;app-title\x07");
    assert_eq!(term.screen.title, "app-title");
    assert_eq!(term.screen.icon_name, "app-title");
    term.write(b"\x1b]1;icon-only\x1b\\");
    assert_eq!(term.screen.icon_name, "icon-only");
    assert_eq!(term.screen.title, "app-title");
    term.write(b"\x1b]2;final-title\x1b\\");
    assert_eq!(term.screen.title, "final-title");

    term.write(b"\x1b]633;A\x07\x1b]633;C\x07\x1b]633;D;3\x07");
    assert_eq!(term.screen.semantic.command_finish_seq, 1);
    assert_eq!(term.screen.semantic.last_exit_status, Some(3));
    term.write(b"\x1b]633;P;Cwd=/tmp/work\x07");
    assert_eq!(term.screen.cwd.as_deref(), Some("/tmp/work"));
}

#[test]
fn osc_color_queries_updates_and_resets() {
    let mut term = Terminal::new(4, 20);
    term.write(b"\x1b]4;1;?\x07");
    let responses: Vec<String> = term
        .drain_pending()
        .into_iter()
        .filter_map(|event| match event {
            TermEvent::Response(bytes) => Some(String::from_utf8_lossy(&bytes).into_owned()),
            _ => None,
        })
        .collect();
    assert!(
        responses
            .iter()
            .any(|r| r == "\x1b]4;1;rgb:cdcd/3131/3131\x1b\\"),
        "unexpected palette response: {responses:?}"
    );

    term.write(b"\x1b]4;1;#00ff00\x07");
    assert_eq!(term.screen.indexed_rgb(1), (0, 255, 0));
    term.write(b"\x1b]10;?\x1b\\\x1b]10;#102030\x1b\\\x1b]11;#000000\x1b\\");
    let response = term
        .drain_pending()
        .into_iter()
        .find_map(|event| match event {
            TermEvent::Response(bytes) => Some(String::from_utf8_lossy(&bytes).into_owned()),
            _ => None,
        })
        .unwrap();
    assert_eq!(response, "\x1b]10;rgb:dcdc/dcdc/dcdc\x1b\\");
    assert_eq!(term.screen.effective_fg_rgb(), (16, 32, 48));
    assert_eq!(term.screen.effective_bg_rgb(), (0, 0, 0));
    term.write(b"\x1b]110\x1b\\\x1b]111\x1b\\\x1b]104;1\x07");
    assert_eq!(term.screen.effective_fg_rgb(), (220, 220, 220));
    assert_eq!(term.screen.effective_bg_rgb(), (30, 30, 30));
    assert_eq!(term.screen.indexed_rgb(1), (205, 49, 49));
}

#[test]
fn osc52_clipboard_write_updates_sequence_and_text() {
    let mut term = Terminal::new(4, 20);
    // "hello 中文" base64 without padding edge cases.
    term.write(b"\x1b]52;c;aGVsbG8g5Lit5paH\x07");
    assert_eq!(term.screen.clipboard_seq, 1);
    assert_eq!(term.screen.clipboard_text, "hello 中文");
    // Primary selection writes are ignored; malformed base64 is ignored.
    term.write(b"\x1b]52;p;cHJpbWFyeQ==\x1b\\");
    term.write(b"\x1b]52;c;***\x1b\\");
    assert_eq!(term.screen.clipboard_seq, 1);
    assert_eq!(term.screen.clipboard_text, "hello 中文");
}

#[test]
fn malformed_osc_does_not_swallow_tui_startup() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1b]133;C\x1b$(__systemd_osc_context_ps0)\x1b[?1049h\x1b[2J\x1b[HOK");
    assert!(
        term.screen.in_alternate_screen(),
        "malformed OSC must abort and allow following 1049h to run"
    );
    assert_eq!(term.screen.cells[0][0].ch, 'O');
}

#[test]
fn utf8_continuation_0x9c_inside_osc_is_not_st() {
    let mut term = Terminal::new(4, 40);
    term.write("\x1b]3008;ctx=\u{251c}\x1b\\".as_bytes());
    term.write(b"B");
    let row = row_plaintext(&term, 0);
    assert_eq!(
        row, "B",
        "UTF-8 box-drawing char must not terminate the OSC early"
    );
}

#[test]
fn osc_incremental_utf8_validation_handles_long_payloads_and_continuations() {
    let mut term = Terminal::new(2, 40);
    let mut payload = b"\x1b]3008;".to_vec();
    payload.extend(std::iter::repeat_n(b'A', 4096));
    payload.extend_from_slice("\u{251c}".as_bytes());
    payload.extend(std::iter::repeat_n(0x9c, 64));
    payload.extend_from_slice(b"\x1b\\");
    payload.push(b'Z');
    term.write(&payload);
    let row = row_plaintext(&term, 0);
    assert!(row.starts_with('Z'), "OSC must terminate cleanly at ESC \\");
}

#[test]
fn alternate_screen_ignores_shell_line_heuristics() {
    let mut term = Terminal::new(4, 20);
    term.write(b"\x1b[?1049h\x1b[2J\x1b[H% hello\rworld");
    let row = row_plaintext(&term, 0);
    assert!(
        row.starts_with("world"),
        "CR on alternate screen must not clear a row starting with %: {row:?}"
    );
    assert!(
        row.contains("lo"),
        "CR on alternate screen overwrites in place without clearing tail: {row:?}"
    );
}

#[test]
fn dec_special_graphics_designation_applies() {
    let mut term = Terminal::new(2, 10);
    term.write(b"\x1b(0q\x1b(Bq");
    assert_eq!(term.screen.cells[0][0].ch, '─');
    assert_eq!(term.screen.cells[0][1].ch, 'q');
}

#[test]
fn csi_8_resize_window_is_ignored() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1b[8;30;100t");
    let pending = term.drain_pending();
    assert!(
        pending.is_empty(),
        "CSI 8 must not resize the grid or PTY (window owned by rsTerminal), got {pending:?}"
    );
    assert_eq!(term.screen.rows, 24);
    assert_eq!(term.screen.cols, 80);
}

#[test]
fn decset_mouse_tracking_modes() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1b[?1006h\x1b[?1002h");
    assert!(term.screen.mouse_sgr_encoding());
    assert!(term.screen.mouse_report_drag());
    term.write(b"\x1b[?1003h");
    assert!(term.screen.mouse_report_motion());
    assert!(term.screen.mouse_tracking_active());
}

#[test]
fn window_size_report_18t() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1b[18t");
    let pending = term.drain_pending();
    assert_eq!(pending.len(), 1);
    let TermEvent::Response(bytes) = pending[0].clone() else {
        panic!("expected window size report");
    };
    assert_eq!(bytes, b"\x1b[8;24;80t");
}

#[test]
fn bare_lf_then_crlf_on_blank_line_is_skipped() {
    let mut term = Terminal::new(4, 40);
    term.write(b"line1\n");
    assert_eq!(term.screen.cursor_y, 1);
    term.write(b"\r\n");
    assert_eq!(
        term.screen.cursor_y, 1,
        "zsh-style \\r\\n on an already blank line must not add another row"
    );
}

#[test]
fn zsh_pre_prompt_sequence_does_not_leave_percent_only_row() {
    let prompt = b"\r\n%                                                                                                                      \r \r\r\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ";
    let mut term = Terminal::new(6, 80);
    term.write(b"last-file-line\n");
    term.write(prompt);
    for (y, _) in term.screen.cells.iter().enumerate() {
        let line = row_plaintext(&term, y);
        if line == "%" {
            panic!("row {y} is lone %% after zsh pre-prompt sequence");
        }
    }
    let cy = term.screen.cursor_y;
    let cursor_line = row_plaintext(&term, cy);
    assert!(
        cursor_line.contains("dwh"),
        "prompt should be on cursor row {cy}, got {cursor_line:?}"
    );
}

#[test]
fn zsh_prompt_sp_not_shown_when_output_ends_with_newline() {
    let mut term = Terminal::new(4, 40);
    // ls-style: line of output ending with LF, then zsh prompt (no PROMPT_SP %).
    term.write(b"file.txt\n");
    term.write(b"\rprompt> ");
    let row0: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        !row0.contains('%'),
        "row0 should be output, not zsh %% marker: {row0:?}"
    );
    let row1: String = term.screen.cells[1].iter().map(|c| c.ch).collect();
    assert!(
        row1.contains("prompt"),
        "prompt should follow on the next line: {row1:?}"
    );
}

#[test]
fn consecutive_newlines_after_output_are_collapsed() {
    let mut term = Terminal::new(3, 80);
    term.write(b"line1");
    term.write(b"\r\n");
    assert_eq!(term.screen.cursor_y, 1);
    term.write(b"\r\n");
    assert_eq!(
        term.screen.cursor_y, 1,
        "second LF right after first should be skipped"
    );
    term.write(b"next");
    assert_eq!(term.screen.cursor_y, 1);
    term.write(b"\r\n");
    assert_eq!(
        term.screen.cursor_y, 2,
        "LF after printed text should apply"
    );
}

#[test]
fn clear_screen_ed2_works() {
    // Simulate `clear` → \x1b[H\x1b[2J → then new prompt
    let mut term = Terminal::new(4, 40);
    term.write(b"some old content that should disappear\n");
    term.write(b"more content on row 2\n");
    assert_ne!(
        term.screen.cells[0][0].ch, ' ',
        "row 0 should have content before clear"
    );

    term.write(b"\x1b[H\x1b[2J");
    // After clear: all cells should be blank spaces
    for (row, cells) in term.screen.cells.iter().take(term.screen.rows).enumerate() {
        let blank = cells
            .iter()
            .all(|c| (c.ch == ' ' || c.ch == '\0') && !c.wide_continuation());
        assert!(blank, "row {row} should be blank after clear");
    }
    assert_eq!(term.screen.cursor_x, 0);
    assert_eq!(term.screen.cursor_y, 0);

    // After clear, cursor at (0,0), shell sends \r\n + prompt →
    // The `\r\n` should NOT be suppressed here because it's a real newline
    // that moves the prompt below the cleared area.
    term.write(b"\r\nprompt> ");
    assert_eq!(
        term.screen.cursor_y, 1,
        "after clear + \\r\\n + prompt, cursor should be on row 1, not {}",
        term.screen.cursor_y
    );
    let row1: String = term.screen.cells[1].iter().map(|c| c.ch).collect();
    assert!(
        row1.contains("prompt"),
        "prompt should appear on row 1, got: {row1:?}"
    );
}

#[test]
fn crlf_is_single_newline() {
    let mut term = Terminal::new(3, 10);
    term.write(b"line1\r\nline2");
    assert_eq!(
        term.screen.cursor_y, 1,
        "LF after CR should advance one row"
    );
    assert_eq!(term.screen.cells[0][0].ch, 'l');
    assert_eq!(term.screen.cells[0][4].ch, '1');
    assert_eq!(term.screen.cells[1][0].ch, 'l');
    assert_eq!(term.screen.cells[1][4].ch, '2');
}

#[test]
fn deferred_cr_applies_before_next_char() {
    let mut term = Terminal::new(1, 10);
    term.write(b"abcde\rxy");
    assert_eq!(term.screen.cells[0][0].ch, 'x');
    assert_eq!(term.screen.cells[0][1].ch, 'y');
    assert_eq!(row_plaintext(&term, 0), "xy");
}

#[test]
fn el_to_eol_fills_with_current_background() {
    let mut term = Terminal::new(1, 16);
    term.write(b"\x1b[44mHEADER\x1b[0K");
    for (i, cell) in term.screen.cells[0].iter().take(12).skip(6).enumerate() {
        let column = i + 6;
        assert_eq!(
            cell.bg,
            crate::screen::Color::Indexed(4),
            "column {column} should keep blue background after EL"
        );
    }
}

#[test]
fn cr_on_alternate_screen_does_not_clear_row_for_partial_redraw() {
    let mut term = Terminal::new(1, 20);
    term.write(b"\x1b[?1049h");
    term.write(b"PID 1234  %CPU 15.0\r");
    term.write(b"PID ");
    let row: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        row.contains('1') && row.contains('%'),
        "partial redraw after CR must keep untouched columns, got {row:?}"
    );
}

#[test]
fn cr_overwrite_clears_trailing_for_progress_bar() {
    let mut term = Terminal::new(1, 80);
    term.write(
            b"Get:48 http://mirrors.example.com/debian bookworm/main amd64 linux-image-6.1.0-48-amd64 amd64 6.1.172-1 [70.2 MB]",
        );
    term.write(b"\rProgress: [ 99%] [#####################################.]");
    let row = row_plaintext(&term, 0);
    assert!(
        row.starts_with("Progress:"),
        "progress should start the line, got {row:?}"
    );
    assert!(
        !row.contains("Get:48") && !row.contains("linux-image"),
        "trailing download text must be cleared, got {row:?}"
    );
}

#[test]
fn zsh_syntax_highlight_patch_after_cr_cub_preserves_line() {
    // zsh-syntax-highlighting: `\r` to column 0, CUF to a token, recolor in place.
    let mut term = Terminal::new(1, 80);
    term.write(b"import base64, io, subprocess, json");
    term.write(b"\r\x1b[7C\x1b[1;33mbase64\x1b[0m");
    let row = row_plaintext(&term, 0);
    assert!(
        row.contains("import") && row.contains("base64") && row.contains("subprocess"),
        "patch highlight must not erase rest of line, got {row:?}"
    );
}

#[test]
fn zsh_backspace_redraw_preserves_char_under_cursor() {
    let mut term = Terminal::new(1, 40);
    term.write(b"hello");
    assert_eq!(term.screen.cursor_x, 5);
    // zsh moves left with BS and re-highlights characters
    term.write(&[0x08, 0x08]);
    assert_eq!(term.screen.cursor_x, 3);
    assert_eq!(term.screen.cells[0][3].ch, 'l');
}

#[test]
fn braille_graph_chars_are_stored_in_cells() {
    let mut term = Terminal::new(1, 8);
    term.write("⣿⢀⡀".as_bytes());
    assert_eq!(term.screen.cells[0][0].ch, '⣿');
    assert_eq!(term.screen.cells[0][1].ch, '⢀');
    assert_eq!(term.screen.cells[0][2].ch, '⡀');
}

#[test]
fn alternate_screen_cub_moves_buffer_columns() {
    let mut term = Terminal::new(10, 60);
    term.write(b"\x1b[?1049h\x1b[2J");
    term.write(b"\x1b[2;2H");
    term.write(b"0123456789012345678901234567890123456789012345");
    assert_eq!(term.screen.cursor_x, 47);
    term.write(b"\x1b[1B");
    assert_eq!(term.screen.cursor_y, 2);
    assert_eq!(term.screen.cursor_x, 47);
    term.write(b"\x1b[47D");
    assert_eq!(
        term.screen.cursor_x, 0,
        "btop-style CUB must use buffer columns in alternate screen"
    );
}

#[test]
fn alternate_screen_preserves_content_on_resize() {
    let mut term = Terminal::new(4, 20);
    term.write(b"\x1b[?1049h\x1b[2J\x1b[H");
    term.write(b"ROW0-OLD-CONTENT-HERE");
    term.screen.resize(6, 30);
    let row0: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        row0.contains("ROW0-OLD-CONTENT"),
        "alternate buffer should preserve existing content on resize until app redraws, got {row0:?}"
    );
    // After the app redraws (e.g. via SIGWINCH), old data is overwritten.
    term.write(b"\x1b[2J\x1b[H");
    term.write(b"ROW0-FRESH-CONTENT");
    let refreshed: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        refreshed.contains("ROW0-FRESH"),
        "after alt-screen app redraws, old content must be replaced, got {refreshed:?}"
    );
}

#[test]
fn alternate_screen_keeps_decsctbm_after_resize() {
    let mut term = Terminal::new(24, 80);
    term.write(b"\x1b[?1049h\x1b[2J\x1b[H\x1b[2;24r\x1b[1;1HBAT");
    term.screen.resize(30, 100);
    term.write(b"\x1b[1;1HBAT");
    let top: String = term.screen.cells[0]
        .iter()
        .filter(|c| c.ch != ' ')
        .map(|c| c.ch)
        .collect();
    assert!(
        top.starts_with("BAT"),
        "header row must stay on line 0 after SIGWINCH, got {top:?}"
    );
}

#[test]
fn alternate_screen_cup_1_1_targets_top_row_with_decom_and_scroll_region() {
    let rows = 24;
    let mut term = Terminal::new(rows, 80);
    term.write(b"\x1b[?1049h\x1b[2J\x1b[H");
    term.write(b"\x1b[?6h");
    term.write(format!("\x1b[2;{rows}r").as_bytes());
    term.write(b"\x1b[1;1H");
    term.write(b"cpu menu preset");
    let top: String = term.screen.cells[0]
        .iter()
        .filter(|c| c.ch != ' ')
        .map(|c| c.ch)
        .collect();
    assert!(
        top.starts_with("cpu"),
        "status bar must paint on screen row 0 (Konsole/btop), got row0={top:?}"
    );
    let second: String = term.screen.cells[1]
        .iter()
        .filter(|c| c.ch != ' ')
        .map(|c| c.ch)
        .collect();
    assert!(
        !second.starts_with("cpu"),
        "status bar must not be shifted to row 1, got row1={second:?}"
    );
}

#[test]
fn alternate_screen_uses_full_height_after_decsctbm() {
    let mut term = Terminal::new(5, 10);
    term.write(b"\x1b[2;4r");
    term.write(b"\x1b[?1049h\x1b[5;1HZ");
    assert_eq!(
        term.screen.cells[4][0].ch, 'Z',
        "CUP to last row must work on a full-height alternate buffer"
    );
}

#[test]
fn ss3_cursor_left_and_right() {
    let mut term = Terminal::new(1, 10);
    term.write(b"abcde");
    assert_eq!(term.screen.cursor_x, 5);
    term.write(b"\x1bOD");
    assert_eq!(term.screen.cursor_x, 4);
    term.write(b"\x1bOC");
    assert_eq!(term.screen.cursor_x, 5);
}

#[test]
fn scrollback_virtual_start_maps_history_to_viewport() {
    let mut term = Terminal::new(3, 8);
    term.write(b"AAA\nBBB\nCCC\nDDD\n");
    let sb = term.screen.scrollback_lines();
    assert!(sb >= 1, "expected scrollback after overflow");

    // offset=1: top viewport row is the newest scrollback line
    assert_eq!(
        term.screen.scrollback_row(sb.saturating_sub(1)).unwrap()[0].ch,
        term.screen.scrollback_row(sb - 1).unwrap()[0].ch
    );

    // offset=sb: top viewport row is the oldest scrollback line
    assert_eq!(term.screen.scrollback_row(0).unwrap()[0].ch, 'A');
}

#[test]
fn indexed_color_cell_is_not_default_fg() {
    use crate::screen::Color;
    assert_ne!(Color::Indexed(244), Color::Default);
}

#[test]
fn gray_suggest_chinese_does_not_shift_left() {
    let mut term = Terminal::new(1, 60);
    term.write(b"\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ");
    term.write(b"vim ");
    let bb_col = term.screen.cells[0]
        .iter()
        .position(|c| c.ch == '\u{bb}')
        .expect("»");
    term.write(b"\x1b[38;5;244m \xe8\x87\xaa\xe5\x8a\xa8\xe4\xbf\x9d\xe5\xad\x98\\ .xmi\x1b[39m");
    assert_eq!(
        term.screen.cells[0][bb_col].ch,
        '\u{bb}',
        "row: {:?}",
        term.screen.cells[0]
            .iter()
            .take(40)
            .map(|c| c.ch)
            .collect::<String>()
    );
}

#[test]
fn gray_suggest_one_space_does_not_shift_left() {
    let mut term = Terminal::new(1, 40);
    term.write(b"\x1b[01;34m~\x1b[00m \xc2\xbb ");
    term.write(b"vim ");
    let bb_col = term.screen.cells[0]
        .iter()
        .position(|c| c.ch == '\u{bb}')
        .expect("» on line");
    let v_col = term.screen.cells[0]
        .iter()
        .position(|c| c.ch == 'v')
        .expect("v on line");
    let cursor_before = term.screen.cursor_x;
    term.write(b"\x1b[38;5;244m");
    assert_eq!(
        term.screen.cursor_x, cursor_before,
        "SGR must not move cursor"
    );
    term.write(b" ");
    assert_eq!(
        term.screen.cells[0][bb_col].ch, '\u{bb}',
        "» must remain after gray space"
    );
    assert_eq!(term.screen.cells[0][v_col].ch, 'v');
    assert_eq!(
        term.screen.cursor_x, cursor_before,
        "POSTDISPLAY leading space does not advance cursor"
    );
}

#[test]
fn zsh_autosuggest_redraw_does_not_corrupt_prompt() {
    let prompt = b"\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ";
    let suggest_text =
        b"\x1b[38;5;244m \xe8\x87\xaa\xe5\x8a\xa8\xe4\xbf\x9d\xe5\xad\x98\\ .xmi\x1b[39m";
    let redraw = b"\x1b[14D\x08\x08\x08\x08\x1b[32mv\x1b[32mi\x1b[32mm\x1b[39m\x1b[1C";
    let mut term = Terminal::new(1, 100);
    term.write(prompt);
    term.write(b"vim ");
    let bb_col = term.screen.cells[0]
        .iter()
        .position(|c| c.ch == '\u{bb}')
        .expect("»");
    let v_col = term.screen.cells[0]
        .iter()
        .position(|c| c.ch == 'v')
        .expect("v");
    term.write(suggest_text);
    assert_eq!(term.screen.cells[0][bb_col].ch, '\u{bb}');
    let after_suggest = term.screen.cursor_x;
    assert_eq!(after_suggest, v_col + 4 + 14, "cursor after POSTDISPLAY");
    term.write(redraw);
    let row: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        term.screen.cells[0][bb_col].ch == '\u{bb}',
        "» corrupted after redraw: {row:?}"
    );
    assert!(!row.contains("~ m"), "stray m in prompt region: {row:?}");
    assert_eq!(term.screen.cells[0][v_col].ch, 'v');
    assert_eq!(term.screen.cursor_x, v_col + 4, "cursor after 'vim '");
}

#[test]
fn postdisplay_leading_space_cursor_matches_zsh_cub() {
    let mut term = Terminal::new(1, 100);
    term.write(b"\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ");
    term.write(b"vim ");
    let start = term.screen.cursor_x;
    term.write(b"\x1b[38;5;244m \xe8\x87\xaa\xe5\x8a\xa8\xe4\xbf\x9d\xe5\xad\x98\\ .xmi\x1b[39m");
    assert_eq!(
        term.screen.cursor_x,
        start + 14,
        "cursor must advance 14 cols (zsh CUB count), not 15"
    );
}

#[test]
fn vim_space_then_gray_autosuggest() {
    use crate::screen::Color;

    let prompt = b"\x1b[01;32mprompt\x1b[00m \xc2\xbb ";
    let mut term = Terminal::new(1, 60);
    term.write(prompt);
    let start = term.screen.cursor_x;
    term.write(b"vim ");
    assert_eq!(term.screen.cursor_x, start + 4);
    // zsh: clear suffix, print gray suggestion, restore cursor
    term.write(b"\x1b[K\x1b[s\x1b[38;5;244m run\x1b[0m\x1b[u");
    assert_eq!(term.screen.cursor_x, start + 4);
    let row = &term.screen.cells[0];
    assert_eq!(row[start].ch, 'v');
    assert_eq!(row[start + 1].ch, 'i');
    assert_eq!(row[start + 2].ch, 'm');
    assert_eq!(row[start + 3].ch, ' ');
    assert_eq!(row[start + 4].ch, 'r');
    assert_eq!(row[start + 4].fg, Color::Indexed(244));
    assert_eq!(row[start + 5].ch, 'u');
    assert_eq!(row[start + 5].fg, Color::Indexed(244));
}

#[test]
fn scosc_scorc_for_inline_suggestion() {
    use crate::screen::Color;

    let mut term = Terminal::new(1, 30);
    term.write(b"ab");
    assert_eq!(term.screen.cursor_x, 2);
    term.write(b"\x1b[s\x1b[38;5;244mzzz\x1b[0m\x1b[u");
    assert_eq!(term.screen.cursor_x, 2);
    let row = &term.screen.cells[0];
    assert_eq!(row[2].ch, 'z');
    assert_eq!(row[2].fg, Color::Indexed(244));
}

#[test]
fn btop_like_status_bar_on_first_row() {
    // Simulate btop's initialization sequence and UI drawing
    let mut term = Terminal::new(24, 80);

    // Step 1: Enter alternate screen (btop uses CSI ?1049h)
    term.write(b"\x1b[?1049h");
    assert!(term.screen.in_alternate_screen(), "should be in alt screen");

    // Step 2: btop typical initialization
    term.write(b"\x1b[22;0;0t"); // save window title (ignored)
    term.write(b"\x1b[?1l"); // reset cursor keys
    term.write(b"\x1b(B"); // set G0 to US ASCII
    term.write(b"\x1b[m"); // reset attributes
    term.write(b"\x1b[?7h"); // set auto-wrap
    term.write(b"\x1b[?12l"); // reset blink cursor
    term.write(b"\x1b[?25l"); // hide cursor
    term.write(b"\x1b[?1000l"); // disable mouse
    term.write(b"\x1b[?1002l"); // disable mouse drag
    term.write(b"\x1b[?1006l"); // disable SGR mouse

    // Step 3: Clear screen and home cursor
    term.write(b"\x1b[2J"); // clear screen
    term.write(b"\x1b[H"); // home cursor

    // Step 4: Draw first row (status bar with box drawing and battery)
    // btop typically draws with colors, but we test basic positioning
    term.write(b"\x1b[1;1H"); // CUP to row 1, col 1
    term.write(b"\x1b[44m"); // set blue background
    term.write(b"\x1b[37m"); // set white foreground
    term.write(b"\xe2\x94\x8c"); // ┌ (U+250C)
    term.write(b"\xe2\x94\x80"); // ─ (U+2500)
    term.write(b" BAT 100% ");
    term.write(b"\xe2\x94\x80"); // ─
    term.write(b"\xe2\x94\x90"); // ┐ (U+2510)
    term.write(b"\x1b[m"); // reset

    // Step 5: Draw second row (CPU bar)
    term.write(b"\x1b[2;1H"); // CUP to row 2, col 1
    term.write(b"CPU \xe2\x96\x88\xe2\x96\x88\xe2\x96\x88 50%"); // CPU ███ 50%

    // Verify first row content
    let row0: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    let row0_trimmed = row0.trim_end().to_string();
    assert!(
        row0_trimmed.contains('\u{250c}'),
        "row 0 should start with ┌, got row0={row0:?}"
    );
    assert!(
        row0_trimmed.contains("BAT"),
        "row 0 should contain BAT, got row0={row0:?}"
    );
    assert!(
        row0_trimmed.contains('\u{2510}'),
        "row 0 should end with ┐, got row0={row0:?}"
    );

    // Verify second row content
    let row1: String = term.screen.cells[1].iter().map(|c| c.ch).collect();
    let row1_trimmed = row1.trim_end().to_string();
    assert!(
        row1_trimmed.contains("CPU"),
        "row 1 should contain CPU, got row1={row1:?}"
    );
    assert!(
        row1_trimmed.contains("50%"),
        "row 1 should contain 50%, got row1={row1:?}"
    );
}

#[test]
fn btop_first_row_survives_resize() {
    // Simulate the exact flow: create terminal, resize, run btop-like output
    let mut term = Terminal::new(24, 80);

    // Simulate first frame resize (24x80 -> 35x100)
    term.resize(35, 100);
    assert_eq!(term.screen.rows, 35);
    assert_eq!(term.screen.cols, 100);

    // Now run btop
    term.write(b"\x1b[?1049h"); // Enter alt screen
    assert!(term.screen.in_alternate_screen());
    assert_eq!(term.screen.rows, 35);
    assert_eq!(term.screen.cols, 100);

    term.write(b"\x1b[?25l"); // Hide cursor
    term.write(b"\x1b[0m"); // Reset
    term.write(b"\x1b[38;2;200;200;200m"); // Light gray fg
    term.write(b"\x1b[48;2;0;0;0m"); // Black bg

    // Draw top border row with ─ and corners
    term.write(b"\x1b[1;1f"); // Position (1,1)
    term.write(b"\xe2\x95\xad"); // ╭ (U+256D)
    for _ in 0..30 {
        term.write(b"\xe2\x94\x80"); // ─
    }
    term.write(b"\xe2\x94\xac"); // ┬
    for _ in 0..60 {
        term.write(b"\xe2\x94\x80"); // ─
    }
    term.write(b"\xe2\x95\xae"); // ╮ (U+256E)

    // Draw left box side and text on row 1
    term.write(b"\x1b[2;1f"); // Position (2,1)
    term.write(b"\xe2\x94\x82 \xe2\x96\x88\xe2\x96\x88 50% \xe2\x94\x82");

    // Now resize while in alt screen (simulating window resize)
    term.screen.resize(40, 120);

    // After resize, old alt-screen content is preserved (not cleared) until
    // the app redraws after SIGWINCH.
    let row0: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        !row0.trim().is_empty(),
        "alt screen should preserve content after resize until app redraws, got row0={row0:?}"
    );

    // Now simulate btop repaint after SIGWINCH
    term.write(b"\x1b[1;1f"); // Re-draw at new size
    term.write(b"\xe2\x95\xad BAT 100% \xe2\x95\xae");
    term.write(b"\x1b[2;1f");
    term.write(b"CPU \xe2\x96\x88\xe2\x96\x88 50%");

    let row0: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(
        row0.contains("BAT"),
        "row 0 should contain BAT after repaint, got row0={row0:?}"
    );

    let row1: String = term.screen.cells[1].iter().map(|c| c.ch).collect();
    assert!(
        row1.contains("CPU"),
        "row 1 should contain CPU after repaint, got row1={row1:?}"
    );
}

#[test]
fn btop_real_output_test() {
    let data = include_bytes!(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/tests/data/btop_data.bin"
    ));
    let mut term = Terminal::new(35, 100);
    term.write(data);

    assert!(term.screen.in_alternate_screen());

    for (row, row_cells) in term.screen.cells.iter().take(5).enumerate() {
        let cells: String = row_cells.iter().map(|c| c.ch).collect();
        eprintln!("ROW{row}: [{:?}]", cells.trim_end());
    }

    let row0: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert!(!row0.trim().is_empty(), "row 0 empty");

    let row1: String = term.screen.cells[1].iter().map(|c| c.ch).collect();
    let row2: String = term.screen.cells[2].iter().map(|c| c.ch).collect();
    assert_ne!(row1.trim_end(), row2.trim_end(), "rows 1,2 identical");
}

#[test]
fn scrollback_logical_line_preserves_content_on_shrink() {
    let mut term = Terminal::new(3, 40);
    // 65 chars @ 40 cols → row0=40 (wrapped=false), row1=25 (wrapped=true).
    term.write(b"AAAAABBBBBCCCCCDDDDDEEEEEFFFFFGGGGGHHHHHIIIIIJJJJJKKKKKLLLLLMMMMM");
    // Scroll both visible rows into scrollback (3 newlines for 3 rows).
    term.write(b"\nXXXXX\nYYYYY\nZZZZZ");

    let sb_rows = term.screen.scrollback_lines();
    assert!(sb_rows > 0, "expected scrollback content");

    // Shrink width — same logical line produces MORE visual rows.
    let old_rows = sb_rows;
    term.resize(3, 20);
    let new_rows = term.screen.scrollback_lines();
    assert!(
        new_rows >= old_rows,
        "visual rows should not decrease on shrink (was {old_rows}, now {new_rows})"
    );

    let all_text: String = (0..term.screen.scrollback_lines())
        .filter_map(|i| term.screen.scrollback_row(i))
        .flat_map(|row| row.into_iter().map(|c| c.ch))
        .collect();
    assert!(
        all_text.contains("AAAAA"),
        "should contain start, got {all_text:?}"
    );
    assert!(
        all_text.contains("MMMMM"),
        "should contain end, got {all_text:?}"
    );
}

#[test]
fn scrollback_logical_line_merges_on_widen() {
    let mut term = Terminal::new(3, 20);
    // 52 chars @ 20 cols → row0=20, row1=20, row2=12, all wrapped continuations.
    term.write(b"AAAABBBBCCCCDDDDEEEEFFFFGGGGHHHHIIIIJJJJKKKKLLLLMMMM");
    term.write(b"\nXXXX\nYYYY\nZZZZ");

    let old_rows = term.screen.scrollback_lines();

    term.resize(3, 40);
    let new_rows = term.screen.scrollback_lines();
    assert!(
        new_rows <= old_rows || new_rows == 0,
        "visual rows should not increase on widen (was {old_rows}, now {new_rows})"
    );

    let new_text: String = (0..term.screen.scrollback_lines())
        .filter_map(|i| term.screen.scrollback_row(i))
        .flat_map(|row| row.into_iter().map(|c| c.ch))
        .collect();
    assert!(
        new_text.contains("AAAA"),
        "{new_text:?} should contain AAAA"
    );
    assert!(
        new_text.contains("MMMM"),
        "{new_text:?} should contain MMMM"
    );
}

#[test]
fn resize_clamps_cursor_to_bounds() {
    let mut term = Terminal::new(4, 30);
    term.write(b"ABCDEFGHIJKLMNOPQRSTUVWXYZ");
    // Cursor is after Z at col 26.
    assert_eq!(term.screen.cursor_y, 0);
    assert_eq!(term.screen.cursor_x, 26);
    // Resize narrower — visible grid is truncated and the cursor
    // lands at its logical position within the last visible segment,
    // not at the rightmost column.
    term.resize(4, 10);
    // Logical line "ABCDEFGHIJKLMNOPQRSTUVWXYZ" reflowed at width 10:
    //   segment 0  cols 0‑9   "ABCDEFGHIJ"
    //   segment 1  cols 0‑9   "KLMNOPQRST"
    //   segment 2  cols 0‑5   "UVWXYZ"      ← cursor after Z = display col 6
    assert_eq!(
        term.screen.cursor_x, 6,
        "cursor at display col 6 in last segment"
    );
    assert_eq!(
        term.screen.cursor_y, 2,
        "cursor on row 2 (third visual segment of the reflowed logical line)"
    );
}

#[test]
fn scrollback_hard_newline_preserves_separate_logical_lines() {
    let mut term = Terminal::new(2, 30);
    // Write two lines with hard newline, then scroll them into scrollback.
    term.write(b"FIRST LINE\nSECOND LINE\nTHIRD LINE\nFOURTH");

    // Resize narrower — logical lines should remain separate in scrollback.
    term.resize(2, 15);

    // No visual row should contain both FIRST and SECOND.
    for row_idx in 0..term.screen.scrollback_lines() {
        if let Some(row) = term.screen.scrollback_row(row_idx) {
            let txt: String = row.iter().map(|c| c.ch).collect();
            assert!(
                !(txt.contains("FIRST") && txt.contains("SECOND")),
                "row {row_idx} must not merge FIRST+SECOND, got {txt:?}"
            );
        }
    }

    // Both keywords should be present somewhere in scrollback.
    let all_text: String = (0..term.screen.scrollback_lines())
        .filter_map(|i| term.screen.scrollback_row(i))
        .flat_map(|row| row.into_iter().map(|c| c.ch))
        .collect();
    assert!(
        all_text.contains("FIRST"),
        "FIRST should be in scrollback, got {all_text:?}"
    );
    assert!(
        all_text.contains("SECOND"),
        "SECOND should be in scrollback, got {all_text:?}"
    );
}

#[test]
fn cjk_resize_no_space_accumulation() {
    // CJK chars are width=2; "文件 视频" is 5 logical chars (文 件 空格 视 频).
    // At width 6: 文(w2)+件(w2)+空格(w1)=5 cols, 视(w2) wraps to row 1.
    // Cell at (row0, col5) is never written → was Cell::default (ch=' ')
    // which reflow interpreted as a real space → extra space each resize.
    let mut term = Terminal::new(5, 6);
    term.write("文件 视频".as_bytes());
    assert_eq!(term.screen.cursor_y, 1, "视 wrapped to row 1");

    // Helper: collect non-null logical chars from row 0.
    fn row0_text(term: &Terminal) -> String {
        term.screen.cells[0]
            .iter()
            .filter(|c| c.ch != '\0' && !c.wide_continuation())
            .map(|c| c.ch)
            .collect::<String>()
    }
    assert_eq!(row0_text(&term), "文件 ", "initial row0: 文 件 space");

    // Shrink to 5 cols then widen back to 6 cols.
    term.resize(5, 5);
    term.resize(5, 6);
    assert_eq!(
        row0_text(&term),
        "文件 ",
        "no extra space after 1 shrink/widen cycle"
    );

    // Repeat 5 more times to guarantee no accumulation.
    for _ in 0..5 {
        term.resize(5, 5);
        term.resize(5, 6);
    }
    assert_eq!(
        row0_text(&term),
        "文件 ",
        "no extra space after 6 shrink/widen cycles"
    );

    assert!(
        term.screen.cursor_y < term.screen.rows,
        "cursor inside screen"
    );
}

#[test]
fn zsh_multiline_heredoc_redraw_preserves_all_lines() {
    // Simulate zsh drawing initial prompt: \r\n%<spaces>\r \r\r<prompt>
    let prompt = b"\r\n%                                                                                                                      \r \r\r\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ";
    let mut term = Terminal::new(10, 80);
    term.write(prompt);
    let prompt_row = term.screen.cursor_y;

    // Simulate zsh redrawing a multi-line heredoc after up-arrow:
    // ESC[10D (CUB 10) + first line, then CR CR LF between each subsequent line
    let redraw = concat!(
        "\x1b[10D",                                   // CUB 10: move cursor back past "echo hello"
        "source /tmp/activate && python3 << 'PYEOF'", // overwrite first line
        "\r\r\n",                                     // CR CR LF → go to next line
        "import base64",                              // line 2
        "\x1b[K",                                     // EL: clear rest of line
        "\r\r\n",                                     // CR CR LF
        "import json",                                // line 3
        "\x1b[K",
        "\r\r\n",         // CR CR LF
        "print('hello')", // line 4
        "\x1b[K",
    );
    term.write(redraw.as_bytes());

    // Each CR CR LF should create a real newline (not be suppressed).
    // After redraw, cursor should be on a row containing "import json" or "print".
    let cy = term.screen.cursor_y;
    assert!(
        cy > prompt_row,
        "cursor should have advanced past prompt row {prompt_row}, got {cy}"
    );

    // Verify that the heredoc lines are on separate rows.
    let row0 = row_plaintext(&term, prompt_row);
    assert!(
        row0.contains("source"),
        "first line should contain 'source' on row {prompt_row}, got {row0:?}"
    );
    let row1 = row_plaintext(&term, prompt_row + 1);
    assert!(
        row1.contains("import base64"),
        "second line should contain 'import base64' on row {}, got {row1:?}",
        prompt_row + 1
    );
    let row2 = row_plaintext(&term, prompt_row + 2);
    assert!(
        row2.contains("import json"),
        "third line should contain 'import json' on row {}, got {row2:?}",
        prompt_row + 2
    );
}

fn count_prompt_only_rows(term: &Terminal) -> usize {
    term.screen
        .cells
        .iter()
        .filter(|row| {
            let text: String = row.iter().map(|c| c.ch).collect();
            let trimmed = text.trim();
            trimmed.starts_with("dwh@") && trimmed.contains('»') && !trimmed.contains("130")
        })
        .count()
}

#[test]
fn resize_shrink_widen_does_not_duplicate_prompt_lines_with_exit_code() {
    // Start narrow so the exit-code padding soft-wraps, then alternate width.
    let ls = b" 111         Apps   Desktop\n ai-models   code   Documents\n";
    let prompt_prefix =
            b"\r\n%                                                                                                                      \r \r\r\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ";
    let exit_pad = b"                                                                                                    130 \xe2\x86\xb5 ";
    let winch_redraw =
            b"\r\r\x1b[0m\x1b[27m\x1b[24m\x1b[J\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \x1b[33m\xc2\xbb\x1b[0m ";
    let exit_redraw = b"                                                                                                    130 \xe2\x86\xb5 ";

    let mut term = Terminal::new(24, 40);
    term.write(ls);
    term.write(prompt_prefix);
    term.write(exit_pad);
    let baseline_prompt_rows = count_prompt_only_rows(&term);
    assert!(
        baseline_prompt_rows >= 1,
        "expected at least one prompt row"
    );

    for cycle in 0..8 {
        term.resize(24, 120);
        term.write(winch_redraw);
        term.write(exit_redraw);
        term.resize(24, 40);
        term.write(winch_redraw);
        term.write(exit_redraw);
        let count = count_prompt_only_rows(&term);
        assert_eq!(
            count, baseline_prompt_rows,
            "cycle {cycle}: prompt row count changed ({count}, expected {baseline_prompt_rows})"
        );
    }
}

#[test]
fn resize_with_zsh_winch_redraw_does_not_duplicate_prompt_lines() {
    let ls = b" 111         Apps   Desktop\n ai-models   code   Documents\n";
    let prompt_prefix =
            b"\r\n%                                                                                                                      \r \r\r\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ";
    let exit_pad = b"                                                                                                    130 \xe2\x86\xb5 ";
    let winch_redraw =
            b"\r\r\x1b[0m\x1b[27m\x1b[24m\x1b[J\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \x1b[33m\xc2\xbb\x1b[0m ";
    let exit_redraw = b"                                                                                                    130 \xe2\x86\xb5 ";

    let mut term = Terminal::new(24, 120);
    term.write(ls);
    term.write(prompt_prefix);
    term.write(exit_pad);
    let baseline = count_prompt_only_rows(&term);

    for cycle in 0..8 {
        term.resize(24, 40);
        term.write(winch_redraw);
        term.write(exit_redraw);
        term.resize(24, 120);
        term.write(winch_redraw);
        term.write(exit_redraw);
        let count = count_prompt_only_rows(&term);
        assert!(
            count <= baseline + 1,
            "cycle {cycle}: too many prompt rows ({count}, baseline {baseline}), cursor_y={}",
            term.screen.cursor_y
        );
    }
}

#[test]
fn zsh_consecutive_cr_cr_lf_advances_on_blank_rows() {
    // After the first `\r\r\n`, the cursor sits at col 0 on a blank row.  zsh repeats
    // `\r\r\n` for each additional line in a multiline history entry; those LFs must
    // not be swallowed by the blank-line skip meant for lone `\r\n`.
    let prompt = b"\r\n%                                                                                                                      \r \r\r\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m~\x1b[00m \xc2\xbb ";
    let mut term = Terminal::new(10, 80);
    term.write(prompt);
    let start_y = term.screen.cursor_y;

    for i in 0..4 {
        term.write(b"\r\r\n");
        assert_eq!(
            term.screen.cursor_y,
            start_y + i + 1,
            "after {} consecutive \\r\\r\\n, cursor should be on row {}",
            i + 1,
            start_y + i + 1
        );
    }
}

#[test]
fn zsh_autosuggest_bs_per_display_col_after_cjk() {
    // zsh-autosuggestions: print gray CJK POSTDISPLAY, then one BS per display column.
    let mut term = Terminal::new(1, 80);
    term.write(b"cd 111/");
    let end = term.screen.cursor_x;
    assert_eq!(end, 7);
    // 新项目5 = 2+2+2+1 = 7 display columns
    term.write(b"\x1b[90m\xe6\x96\xb0\xe9\xa1\xb9\xe7\x9b\xae5\x1b[39m");
    assert_eq!(term.screen.cursor_x, end + 7);
    term.write(b"\x08\x08\x08\x08\x08\x08\x08");
    assert_eq!(
        term.screen.cursor_x, end,
        "7 BS over CJK suggestion must return to end of cd 111/"
    );
}

#[test]
fn zsh_menu_complete_then_cjk_autosuggest_restores_cursor() {
    // Reduced capture: after accepting `cd 111/`, omz autosuggest paints gray
    // `新项目5` at CUF 44 and restores with 7×BS.
    let mut term = Terminal::new(3, 100);
    term.write(
        b"\x1b[01;32mdwh@dwh-82sk\x1b[00m \x1b[01;34m/tmp/rsterm-comp-test\x1b[00m \xc2\xbb ",
    );
    term.write(b"cd 111/");
    // autosuggest path from captured omz enter tail
    term.write(b"\r\r\n\x1b[J\x1b[A\x1b[44C\x1b[90m\xe6\x96\xb0\xe9\xa1\xb9\xe7\x9b\xae5\x1b[39m\x08\x08\x08\x08\x08\x08\x08");
    assert_eq!(
        term.screen.cursor_x, 44,
        "cursor must sit after cd 111/, not inside it"
    );
    let row: String = term.screen.cells[term.screen.cursor_y]
        .iter()
        .map(|c| c.ch)
        .collect::<String>()
        .trim_end()
        .to_string();
    assert!(row.contains("cd 111/"), "row={row:?}");
}

#[test]
fn bel_increments_monotonic_counter() {
    let mut term = Terminal::new(2, 20);
    assert_eq!(term.screen.bell_seq, 0);
    term.write(b"hello\x07");
    assert_eq!(term.screen.bell_seq, 1);
    term.write(b"\x07\x07");
    assert_eq!(term.screen.bell_seq, 3);
}

#[test]
fn osc8_hyperlinks_attach_to_cells_and_clear() {
    let mut term = Terminal::new(2, 40);
    term.write(b"\x1b]8;;https://example.com\x1b\\link\x1b]8;;\x1b\\ plain");
    let linked = term.screen.cells[0][0].hyperlink;
    assert_ne!(linked, 0);
    assert_eq!(
        term.screen.hyperlink_url(linked),
        Some("https://example.com")
    );
    assert_eq!(term.screen.cells[0][3].hyperlink, linked);
    assert_eq!(term.screen.cells[0][5].hyperlink, 0);
}

#[test]
fn plain_vt_crlf_preserves_blank_lines_without_zsh_quirks() {
    let mut term = Terminal::new(6, 40);
    term.set_zsh_quirks(false);
    term.write(b"one\r\ntwo\r\n\r\nthree");
    let row = |y: usize| -> String {
        term.screen.cells[y]
            .iter()
            .map(|c| c.ch)
            .collect::<String>()
            .trim_end()
            .to_string()
    };
    assert_eq!(row(0), "one");
    assert_eq!(row(1), "two");
    assert_eq!(row(2), "");
    assert_eq!(row(3), "three");
    assert_eq!((term.screen.cursor_y, term.screen.cursor_x), (3, 5));
}

#[test]
fn plain_vt_carriage_return_overwrites_without_clearing_tail() {
    let mut term = Terminal::new(4, 20);
    term.set_zsh_quirks(false);
    term.write(b"abcdef\rXY");
    let row: String = term.screen.cells[0]
        .iter()
        .map(|c| c.ch)
        .collect::<String>()
        .trim_end()
        .to_string();
    assert_eq!(row, "XYcdef");
    assert_eq!((term.screen.cursor_y, term.screen.cursor_x), (0, 2));
}

#[test]
fn plain_vt_tab_completion_redraw_stays_on_prompt_line() {
    let mut term = Terminal::new(6, 40);
    term.set_zsh_quirks(false);
    term.write(b"prompt> fo\r\x1b[Kprompt> foo.txt");
    let row: String = term.screen.cells[0]
        .iter()
        .map(|c| c.ch)
        .collect::<String>()
        .trim_end()
        .to_string();
    assert_eq!(row, "prompt> foo.txt");
    assert_eq!((term.screen.cursor_y, term.screen.cursor_x), (0, 15));
}

#[test]
fn synchronized_update_frames_are_exposed_atomically() {
    let mut term = Terminal::new(4, 20);
    term.write(b"\x1b[?2026h\x1b[1;1Hpartial");
    // The incomplete synchronized frame must not leak into the screen yet.
    assert_eq!(row_plaintext(&term, 0), "");
    assert_eq!((term.screen.cursor_y, term.screen.cursor_x), (0, 0));

    // Closing marker split across chunks still commits the whole frame.
    term.write(b"\x1b[?20");
    term.write(b"26l");
    assert_eq!(row_plaintext(&term, 0), "partial");
    assert_eq!((term.screen.cursor_y, term.screen.cursor_x), (0, 7));

    // A subsequent synchronized redraw replaces content only after its end.
    term.write(b"\x1b[?2026h\x1b[1;1H\x1b[2Knext\x1b[?2026l");
    assert_eq!(row_plaintext(&term, 0), "next");
}

#[test]
fn synchronized_update_start_marker_can_split_across_writes() {
    let mut term = Terminal::new(2, 20);
    term.write(b"\x1b[?202");
    assert_eq!(row_plaintext(&term, 0), "");
    term.write(b"6h\x1b[2;3Hx");
    assert_eq!(row_plaintext(&term, 1), "");
    term.write(b"\x1b[?2026l");
    assert_eq!(row_plaintext(&term, 1), "  x");
    assert_eq!((term.screen.cursor_y, term.screen.cursor_x), (1, 3));
}

#[test]
fn auto_colors_store_categories_only_for_default_foreground_cells() {
    let mut term = Terminal::new(3, 48);
    term.set_zsh_quirks(false);
    term.write(b"ERROR failed \"quoted\" 42 // note");
    term.flush_auto_colors();
    let row = &term.screen.cells[0];
    assert_eq!(row[0].auto_color(), AutoColor::LogError);
    assert_eq!(row[4].auto_color(), AutoColor::LogError);
    assert_eq!(row[14].auto_color(), AutoColor::String);
    assert_eq!(row[23].auto_color(), AutoColor::Number);
    assert_eq!(row[26].auto_color(), AutoColor::Comment);
    // Spaces between tokens stay uncolored.
    assert_eq!(row[5].auto_color(), AutoColor::None);

    let mut explicit = Terminal::new(2, 32);
    explicit.write(b"\x1b[31mERROR 42\x1b[0m WARN");
    explicit.flush_auto_colors();
    assert_eq!(explicit.screen.cells[0][0].fg, Color::Indexed(1));
    assert_eq!(
        explicit.screen.cells[0][0].auto_color(),
        AutoColor::None,
        "explicit ANSI foreground must not receive a stored auto color"
    );
    assert_eq!(explicit.screen.cells[0][6].auto_color(), AutoColor::None);
    assert_eq!(
        explicit.screen.cells[0][9].auto_color(),
        AutoColor::LogWarning
    );

    let mut reverse = Terminal::new(1, 16);
    reverse.write(b"\x1b[7m42\x1b[27m");
    reverse.flush_auto_colors();
    assert_eq!(reverse.screen.cells[0][0].auto_color(), AutoColor::None);
}

#[test]
fn auto_colors_survive_scrollback_and_resize_reflow() {
    let mut term = Terminal::new(2, 40);
    term.set_zsh_quirks(false);
    // Both lines arrive in one write, so the first row is flushed before it is
    // moved into scrollback.
    term.write(b"ERROR 12345\nWARN 67890\n");
    term.flush_auto_colors();
    let first = term.screen.scrollback_row(0).expect("first line scrolled");
    assert_eq!(first[0].auto_color(), AutoColor::LogError);
    assert_eq!(first[6].auto_color(), AutoColor::Number);

    term.resize(4, 8);
    let mut error_cells = 0usize;
    let mut number_cells = 0usize;
    let mut count_row = |row: &[Cell]| {
        error_cells += row
            .iter()
            .filter(|cell| cell.auto_color() == AutoColor::LogError)
            .count();
        number_cells += row
            .iter()
            .filter(|cell| cell.auto_color() == AutoColor::Number)
            .count();
    };
    for line in 0..term.screen.scrollback_lines() {
        if let Some(row) = term.screen.scrollback_row(line) {
            count_row(&row);
        }
    }
    for row in &term.screen.cells {
        count_row(row);
    }
    assert!(error_cells >= 5, "ERROR tokens lost across reflow");
    assert!(number_cells >= 10, "number tokens lost across reflow");
}

#[test]
fn auto_colors_recompute_when_row_content_is_overwritten() {
    let mut term = Terminal::new(2, 24);
    term.set_zsh_quirks(false);
    term.write(b"42");
    term.flush_auto_colors();
    assert_eq!(term.screen.cells[0][0].auto_color(), AutoColor::Number);
    term.write(b"\r  ");
    term.flush_auto_colors();
    assert_eq!(term.screen.cells[0][0].auto_color(), AutoColor::None);
    assert_eq!(term.screen.cells[0][1].auto_color(), AutoColor::None);
    term.write(b"\rERROR");
    term.flush_auto_colors();
    assert_eq!(term.screen.cells[0][0].auto_color(), AutoColor::LogError);
}

#[test]
fn auto_colors_follow_alternate_screen_save_and_restore() {
    let mut term = Terminal::new(2, 24);
    term.set_zsh_quirks(false);
    term.write(b"ERROR");
    term.flush_auto_colors();
    assert_eq!(term.screen.cells[0][0].auto_color(), AutoColor::LogError);
    term.write(b"\x1b[?1049h12");
    term.flush_auto_colors();
    assert_eq!(
        term.screen.cells[0][0].auto_color(),
        AutoColor::None,
        "alternate-screen TUIs keep their own colors"
    );
    term.write(b"\x1b[?1049l");
    term.flush_auto_colors();
    assert_eq!(term.screen.cells[0][0].auto_color(), AutoColor::LogError);
}

#[test]
fn auto_colors_only_apply_to_output_written_while_enabled() {
    let mut term = Terminal::new(4, 24);
    term.set_zsh_quirks(false);
    term.set_auto_highlight_enabled(false);
    term.write(b"ERROR 12\n");
    term.write(b"WARN 34\n");
    term.flush_auto_colors();
    for row in term.screen.cells.iter().take(2) {
        assert!(
            row.iter().all(|cell| cell.auto_color() == AutoColor::None),
            "output written while disabled must stay uncolored"
        );
    }

    term.set_auto_highlight_enabled(true);
    term.flush_auto_colors();
    for row in term.screen.cells.iter().take(2) {
        assert!(
            row.iter().all(|cell| cell.auto_color() == AutoColor::None),
            "enabling must not retroactively color existing rows"
        );
    }

    term.write(b"INFO 99");
    term.flush_auto_colors();
    let row = term.screen.cursor_y;
    assert_eq!(term.screen.cells[row][0].auto_color(), AutoColor::LogInfo);
    assert_eq!(term.screen.cells[row][5].auto_color(), AutoColor::Number);

    term.set_auto_highlight_enabled(false);
    term.write(b"\rFAIL 77");
    term.flush_auto_colors();
    assert!(
        term.screen.cells[row]
            .iter()
            .all(|cell| cell.auto_color() == AutoColor::None),
        "rewriting a row while disabled clears its stored colors"
    );
}

#[test]
fn scrollback_visual_rows_trim_default_trailing_cells() {
    let mut term = Terminal::new(2, 80);
    term.set_zsh_quirks(false);
    term.write(b"hi\nsecond\nthree\n");
    term.flush_auto_colors();
    let row = term.screen.scrollback_row(0).expect("scrolled row");
    assert_eq!(
        row.len(),
        2,
        "short scrollback row should not keep 80 columns"
    );
    assert_eq!(row[0].ch, 'h');
    assert_eq!(row[1].ch, 'i');
    let row2 = term.screen.scrollback_row(1).expect("second scrolled row");
    assert_eq!(row2.len(), 6);
    assert!(std::mem::size_of::<Cell>() <= 32);
}

#[test]
fn oversized_csi_counts_are_clamped_without_panic_or_hang() {
    let mut term = Terminal::new(24, 80);
    let huge = u64::MAX;
    let seq = format!(
        "\x1b[{huge}A\x1b[{huge}B\x1b[{huge}C\x1b[{huge}D\x1b[{huge}E\x1b[{huge}F\
         \x1b[{huge}G\x1b[{huge};{huge}H\x1b[{huge}L\x1b[{huge}M\x1b[{huge}P\x1b[{huge}@\
         \x1b[{huge}S\x1b[{huge}T\x1b[{huge}X\x1b[{huge}d\x1b[1;{huge}r"
    );
    term.write(seq.as_bytes());
    assert!(term.screen.cursor_x < term.screen.cols);
    assert!(term.screen.cursor_y < term.screen.rows);
}

#[test]
fn selftest_negative_csi_params_do_not_panic() {
    let mut term = Terminal::new(10, 20);
    term.write(b"\x1b[-1;5H\x1b[-9A\x1b[-9999L\x1b[-9999@");
    assert!(term.screen.cursor_x < term.screen.cols);
    assert!(term.screen.cursor_y < term.screen.rows);
}

#[test]
fn dirty_auto_rows_tokenize_from_snapshot_and_apply() {
    use crate::screen::compute_row_auto_colors;
    let mut term = Terminal::new(2, 32);
    term.write(b"ERROR 42");
    let snapshots = term.screen.take_dirty_auto_rows();
    assert_eq!(snapshots.len(), 1);
    let (row, hash, cells) = &snapshots[0];
    let colors = compute_row_auto_colors(cells);
    assert!(
        term.screen
            .apply_auto_colors_if_row_unchanged(*row, *hash, &colors)
    );
    assert_eq!(term.screen.cells[0][0].auto_color(), AutoColor::LogError);
    assert_eq!(term.screen.cells[0][6].auto_color(), AutoColor::Number);

    // A snapshot computed before a row mutation is rejected and marks the row
    // dirty again for the next pass.
    term.write(b"\rWARN");
    let stale = term.screen.take_dirty_auto_rows();
    let (row, hash, cells) = &stale[0];
    let stale_colors = compute_row_auto_colors(cells);
    term.write(b"\rX");
    assert!(
        !term
            .screen
            .apply_auto_colors_if_row_unchanged(*row, *hash, &stale_colors)
    );
    assert!(!term.screen.take_dirty_auto_rows().is_empty());
}

#[test]
fn dirty_auto_jobs_tokenize_scrollback_rows_without_sync_flush() {
    use crate::screen::{AutoRowTarget, ComputedAutoRow, compute_row_auto_colors};
    let mut term = Terminal::new(2, 40);
    term.set_zsh_quirks(false);
    // Two lines on a two-row screen move the first into scrollback while both
    // are still pending auto-color tokenization.
    term.write(b"ERROR 12345\nWARN 67890\n");
    let jobs = term.screen.take_dirty_auto_jobs();
    assert!(
        jobs.iter()
            .any(|job| matches!(job.target, AutoRowTarget::Scrollback { .. }))
    );
    for job in jobs {
        let rows: Vec<ComputedAutoRow> = job
            .rows
            .iter()
            .map(|snapshot| ComputedAutoRow {
                start: snapshot.start,
                end: snapshot.end,
                hash: snapshot.hash,
                colors: compute_row_auto_colors(&snapshot.cells),
            })
            .collect();
        assert!(term.screen.apply_auto_color_job(job.target, &rows));
    }
    // Job markers were retained until phase 3, so a second take is empty.
    assert!(term.screen.take_dirty_auto_jobs().is_empty());
    let first = term.screen.scrollback_row(0).expect("first line scrolled");
    assert_eq!(first[0].auto_color(), AutoColor::LogError);
    assert_eq!(first[6].auto_color(), AutoColor::Number);
}

#[test]
fn dirty_auto_jobs_respect_per_tick_row_budget() {
    use crate::screen::{AutoRowTarget, ComputedAutoRow, compute_row_auto_colors};
    let mut term = Terminal::new(8, 24);
    term.set_zsh_quirks(false);
    for _ in 0..5 {
        term.write(b"ERROR 42\n");
    }
    let mut batches = 0;
    let mut applied = 0usize;
    loop {
        let (jobs, truncated) = term.screen.take_dirty_auto_jobs_budgeted(2);
        if jobs.is_empty() {
            assert!(!truncated);
            break;
        }
        batches += 1;
        for job in jobs {
            assert!(matches!(job.target, AutoRowTarget::Visible(_)));
            let rows: Vec<ComputedAutoRow> = job
                .rows
                .iter()
                .map(|snapshot| ComputedAutoRow {
                    start: snapshot.start,
                    end: snapshot.end,
                    hash: snapshot.hash,
                    colors: compute_row_auto_colors(&snapshot.cells),
                })
                .collect();
            assert!(term.screen.apply_auto_color_job(job.target, &rows));
            applied += rows.len();
        }
        if !truncated {
            break;
        }
    }
    assert!(batches >= 2);
    assert!(applied >= 5);
}

#[test]
fn dirty_auto_jobs_do_not_report_backlog_when_all_rows_fit_budget() {
    use crate::screen::{AutoRowTarget, ComputedAutoRow, compute_row_auto_colors};
    let mut term = Terminal::new(8, 24);
    term.set_zsh_quirks(false);
    for _ in 0..30 {
        term.write(b"ERROR 42\n");
    }
    let (jobs, truncated) = term.screen.take_dirty_auto_jobs_budgeted(128);
    assert!(!jobs.is_empty());
    assert!(
        !truncated,
        "all dirty visible and scrollback rows fit within the tick budget"
    );
    for job in jobs {
        let rows: Vec<ComputedAutoRow> = job
            .rows
            .iter()
            .map(|snapshot| ComputedAutoRow {
                start: snapshot.start,
                end: snapshot.end,
                hash: snapshot.hash,
                colors: compute_row_auto_colors(&snapshot.cells),
            })
            .collect();
        let target = match &job.target {
            AutoRowTarget::Visible(y) => AutoRowTarget::Visible(*y),
            AutoRowTarget::Scrollback { line_id, cols } => AutoRowTarget::Scrollback {
                line_id: *line_id,
                cols: *cols,
            },
        };
        assert!(term.screen.apply_auto_color_job(target, &rows));
    }
    let (remaining, truncated) = term.screen.take_dirty_auto_jobs_budgeted(128);
    assert!(remaining.is_empty());
    assert!(!truncated);
}

#[test]
fn dirty_auto_jobs_paginate_very_long_wrapped_scrollback_lines() {
    use crate::screen::{AutoRowTarget, ComputedAutoRow, compute_row_auto_colors};
    let mut term = Terminal::new(4, 10);
    term.set_zsh_quirks(false);
    for _ in 0..40 {
        term.write(b"ERROR ");
    }
    term.write(b"\n");
    assert!(term.screen.scrollback_lines() > 4);
    let mut scrollback_jobs = 0usize;
    for _ in 0..2000 {
        let (jobs, truncated) = term.screen.take_dirty_auto_jobs_budgeted(3);
        if jobs.is_empty() {
            assert!(!truncated);
            break;
        }
        for job in jobs {
            assert!(job.rows.len() <= 3);
            if matches!(job.target, AutoRowTarget::Scrollback { .. }) {
                scrollback_jobs += 1;
            }
            let rows: Vec<ComputedAutoRow> = job
                .rows
                .iter()
                .map(|snapshot| ComputedAutoRow {
                    start: snapshot.start,
                    end: snapshot.end,
                    hash: snapshot.hash,
                    colors: compute_row_auto_colors(&snapshot.cells),
                })
                .collect();
            let target = match &job.target {
                AutoRowTarget::Visible(y) => AutoRowTarget::Visible(*y),
                AutoRowTarget::Scrollback { line_id, cols } => AutoRowTarget::Scrollback {
                    line_id: *line_id,
                    cols: *cols,
                },
            };
            assert!(term.screen.apply_auto_color_job(target, &rows));
        }
    }
    assert!(
        scrollback_jobs >= 2,
        "long wrapped lines should be processed in bounded batches"
    );
}

#[test]
fn grapheme_combining_and_emoji_clusters_stay_in_one_cell() {
    let mut term = Terminal::new(1, 30);
    term.set_zsh_quirks(false);
    term.write("e\u{0301} ".as_bytes());
    assert_eq!(term.screen.cells[0][0].ch, 'e');
    assert_eq!(
        term.screen.cell_grapheme(&term.screen.cells[0][0]),
        Some("e\u{0301}")
    );
    assert_eq!(term.screen.cursor_x, 2);

    let emoji_col = term.screen.cursor_x;
    let emoji = "👨‍👩‍👧‍👦";
    term.write(emoji.as_bytes());
    // Base emoji occupies two cells; joined ZWJ scalars extend the cluster
    // without advancing the cursor.
    assert_eq!(term.screen.cursor_x, emoji_col + 2);
    assert_eq!(
        term.screen
            .cell_grapheme(&term.screen.cells[0][emoji_col])
            .unwrap_or(""),
        emoji
    );
    assert!(term.screen.cells[0][emoji_col + 1].wide_continuation());

    let heart_col = term.screen.cursor_x;
    term.write("❤\u{fe0f}".as_bytes());
    let heart = term
        .screen
        .cell_grapheme(&term.screen.cells[0][heart_col])
        .expect("heart cluster");
    assert!(heart.contains('❤'));
    assert!(heart.contains('\u{fe0f}'));
    assert!(term.screen.cells[0][heart_col + 1].wide_continuation());
    assert_eq!(term.screen.cursor_x, heart_col + 2);

    let flag_col = term.screen.cursor_x;
    term.write("🇨🇳".as_bytes());
    assert_eq!(
        term.screen
            .cell_grapheme(&term.screen.cells[0][flag_col])
            .unwrap_or(""),
        "🇨🇳"
    );
    assert!(term.screen.cells[0][flag_col + 1].wide_continuation());
    assert_eq!(term.screen.cursor_x, flag_col + 2);
}

#[test]
fn sgr_colon_subparams_and_extended_attributes() {
    let mut term = Terminal::new(2, 20);
    term.set_zsh_quirks(false);
    term.write(b"\x1b[4:3;38:2::10:20:30;48:5:196;58:2::1:2:3;53;8;9mX");
    let cell = term.screen.cells[0][0];
    assert!(cell.underline());
    assert_eq!(cell.underline_style(), 2);
    assert_eq!(cell.fg, Color::Rgb(10, 20, 30));
    assert_eq!(cell.bg, Color::Indexed(196));
    assert_eq!(cell.underline_color, Color::Rgb(1, 2, 3));
    assert!(cell.overline());
    assert!(cell.conceal());
    assert!(cell.strikethrough());
    term.write(b"\x1b[24;59;55;28;29;8;28mY");
    let reset = term.screen.cells[0][1];
    assert!(!reset.underline());
    assert_eq!(reset.underline_color, Color::Default);
    assert!(!reset.overline());
    assert!(!reset.conceal());
    assert!(!reset.strikethrough());
}

#[test]
fn private_modify_other_keys_does_not_apply_sgr_or_scorc() {
    let mut term = Terminal::new(2, 20);
    term.set_zsh_quirks(false);
    term.write(b"\x1b[>4;2mX");
    let cell = term.screen.cells[0][0];
    assert_eq!(cell.ch, 'X');
    assert!(!cell.underline(), "CSI >4;2m must not be treated as SGR");
    assert!(!cell.dim());
    assert_eq!(term.screen.modify_other_keys_mode(), 2);

    term.write(b"\x1b[2;5H\x1b[>2u\x1b[>1u\x1b[<u");
    assert_eq!((term.screen.cursor_x, term.screen.cursor_y), (4, 1));
    term.write(b"\x1b[?u");
    let reply = term.drain_pending();
    assert_eq!(reply.len(), 1);
    match &reply[0] {
        TermEvent::Response(bytes) => assert_eq!(bytes.as_slice(), b"\x1b[?2u"),
        other => panic!("unexpected reply: {other:?}"),
    }
}

#[test]
fn decsc_restores_full_rendition_and_1048_saves_cursor() {
    let mut term = Terminal::new(2, 20);
    term.set_zsh_quirks(false);
    term.write(b"\x1b[1;31mA\x1b7\x1b[0;32mBC\x1b8D");
    let d = term.screen.cells[0][1];
    assert_eq!(d.ch, 'D');
    assert!(d.bold());
    assert_eq!(d.fg, Color::Indexed(1));

    term.write(b"\x1b[2;1H\x1b[?1048h\x1b[2;5H\x1b[?1048lZ");
    let row2: String = term.screen.cells[1].iter().map(|c| c.ch).collect();
    assert_eq!(row2.trim_end(), "Z");
}

#[test]
fn missing_vt_controls_work() {
    let mut term = Terminal::new(4, 30);
    term.set_zsh_quirks(false);

    // DECALN
    term.write(b"\x1b#8");
    assert_eq!(term.screen.cells[3][29].ch, 'E');

    // DECSCUSR + DECSTR
    term.write(b"\x1b[4 q\x1b[1m\x1b[!p");
    assert_eq!(term.screen.cursor_style(), 4);
    term.write(b"Z");
    assert!(!term.screen.cells[0][0].bold());

    // REP
    let mut term = Terminal::new(2, 20);
    term.set_zsh_quirks(false);
    term.write(b"ab\x1b[3b");
    let line: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert_eq!(line.trim_end(), "abbbb");

    // HPA + TBC + CHT/CBT
    let mut term = Terminal::new(2, 20);
    term.set_zsh_quirks(false);
    term.write(b"\x1b[5`");
    assert_eq!(term.screen.cursor_x, 4);
    term.write(b"\x1b[g\x1b[1G\x1b[1I");
    assert_eq!(term.screen.cursor_x, 8);
    term.write(b"\x1b[1Z");
    assert_eq!(term.screen.cursor_x, 0);

    // IRM insert mode
    let mut term = Terminal::new(2, 20);
    term.set_zsh_quirks(false);
    term.write(b"\x1b[4habc\x1b[1GX");
    let line: String = term.screen.cells[0].iter().map(|c| c.ch).collect();
    assert_eq!(line.trim_end(), "Xabc");

    // LNM newline mode
    let mut term = Terminal::new(3, 20);
    term.set_zsh_quirks(false);
    term.write(b"\x1b[20hab\ncd");
    assert_eq!(term.screen.cells[0][0].ch, 'a');
    assert_eq!(term.screen.cells[1][0].ch, 'c');

    // Title stack CSI 22/23 t
    let mut term = Terminal::new(2, 20);
    term.write(b"\x1b]2;one\x1b\\\x1b[22t\x1b]2;two\x1b\\\x1b[23t");
    assert_eq!(term.screen.title, "one");
}

#[test]
fn query_replies_include_decrqm_decrqss_and_xtgettcap() {
    let mut term = Terminal::new(24, 80);
    term.set_zsh_quirks(false);
    term.write(b"\x1b[?1004h\x1b[?1004$p\x1b[4h\x1b[4$p");
    let replies: Vec<Vec<u8>> = term
        .drain_pending()
        .into_iter()
        .filter_map(|e| match e {
            TermEvent::Response(bytes) => Some(bytes),
            _ => None,
        })
        .collect();
    assert_eq!(replies.len(), 2);
    assert_eq!(replies[0], b"\x1b[?1004;1$y");
    assert_eq!(replies[1], b"\x1b[4;1$y");

    term.write(b"\x1bP$qm\x1b\\");
    let reply = term.drain_pending();
    match &reply[0] {
        TermEvent::Response(bytes) => {
            let text = String::from_utf8_lossy(bytes);
            assert!(
                text.starts_with("\x1bP1$r0m"),
                "SGR DECRQSS reply: {text:?}"
            );
            assert!(text.ends_with("\x1b\\"));
        }
        other => panic!("unexpected reply: {other:?}"),
    }

    term.write(b"\x1bP$qr\x1b\\");
    let reply = term.drain_pending();
    match &reply[0] {
        TermEvent::Response(bytes) => assert_eq!(bytes.as_slice(), b"\x1bP1$r1;24r\x1b\\"),
        other => panic!("unexpected reply: {other:?}"),
    }

    term.write(b"\x1bP+q546e\x1b\\");
    let reply = term.drain_pending();
    match &reply[0] {
        TermEvent::Response(bytes) => {
            let text = String::from_utf8_lossy(bytes);
            assert!(text.contains("1+r546e="), "XTGETTCAP Tn reply: {text:?}");
        }
        other => panic!("unexpected reply: {other:?}"),
    }
}

#[test]
fn osc_notifications_pointer_and_cwd() {
    let mut term = Terminal::new(2, 40);
    term.write(b"\x1b]777;notify;Build;Done\x07");
    assert_eq!(term.screen.notification_seq(), 1);
    assert_eq!(term.screen.notification_title(), "Build");
    assert_eq!(term.screen.notification_body(), "Done");
    term.write(b"\x1b]9;Hello\x07");
    assert_eq!(term.screen.notification_seq(), 2);
    assert_eq!(term.screen.notification_body(), "Hello");
    term.write(b"\x1b]22;pointer\x07");
    assert_eq!(term.screen.pointer_shape(), "pointer");
    term.write(b"\x1b]22;\x07");
    assert_eq!(term.screen.pointer_shape(), "");
    term.write(b"\x1b]133;P;Cwd=/tmp/demo\x07");
    assert_eq!(term.screen.cwd.as_deref(), Some("/tmp/demo"));
}

#[test]
fn mouse_encodings_and_private_modes() {
    let mut term = Terminal::new(4, 40);
    assert_eq!(term.screen.mouse_encoding(), 0);
    term.write(b"\x1b[?1005h");
    assert_eq!(term.screen.mouse_encoding(), 1);
    let utf8 = crate::frame::encode_mouse_event(1, 0, 1, 2, false, false, 0, 0);
    assert!(utf8.starts_with(b"\x1b[M"));
    term.write(b"\x1b[?1015h");
    assert_eq!(term.screen.mouse_encoding(), 3);
    assert_eq!(
        crate::frame::encode_mouse_event(3, 0, 2, 3, false, false, 0, 0),
        b"\x1b[32;3;4M"
    );
    term.write(b"\x1b[?1016h");
    assert_eq!(term.screen.mouse_encoding(), 4);
    assert_eq!(
        crate::frame::encode_mouse_event(4, 0, 2, 3, false, false, 120, 45),
        b"\x1b[<0;120;45M"
    );
    term.write(b"\x1b[?1006h");
    assert_eq!(term.screen.mouse_encoding(), 2);
    assert_eq!(
        crate::frame::encode_mouse_event(2, 0, 2, 3, true, false, 0, 0),
        b"\x1b[<0;3;4m"
    );
    assert_eq!(
        crate::frame::encode_mouse_event(0, 0, 2, 3, true, false, 0, 0),
        b"\x1b[M\x23\x23\x24"
    );
    term.write(b"\x1b[?1004h\x1b[?1002h");
    assert!(term.screen.focus_reporting_enabled());
    assert!(term.screen.mouse_report_drag());
    assert!(!term.screen.mouse_report_clicks());
}

#[test]
fn c1_8bit_controls_work_without_breaking_utf8() {
    let mut term = Terminal::new(2, 20);
    term.set_zsh_quirks(false);
    term.write(b"\x9b2;1HOK");
    term.write(b"\x9d2;C1\x9c");
    assert_eq!(term.screen.title, "C1");
    assert_eq!(term.screen.cells[1][0].ch, 'O');
    assert_eq!(term.screen.cells[1][1].ch, 'K');
    term.write("中文".as_bytes());
    assert_eq!(term.screen.cells[1][2].ch, '中');
}

#[test]
fn window_pixel_size_queries_use_updated_cell_metrics() {
    let mut term = Terminal::new(10, 20);
    term.screen.set_cell_pixel_size(9, 18);
    term.write(b"\x1b[14t\x1b[16t");
    let replies: Vec<Vec<u8>> = term
        .drain_pending()
        .into_iter()
        .filter_map(|e| match e {
            TermEvent::Response(bytes) => Some(bytes),
            _ => None,
        })
        .collect();
    assert_eq!(replies.len(), 2);
    assert_eq!(replies[0], b"\x1b[4;180;180t");
    assert_eq!(replies[1], b"\x1b[6;18;9t");
}

fn tiny_png_b64() -> String {
    let mut out = Vec::new();
    {
        let mut enc = png::Encoder::new(&mut out, 2, 2);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        let mut w = enc.write_header().unwrap();
        w.write_image_data(&[
            255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255,
        ])
        .unwrap();
        w.finish().unwrap();
    }
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut b64 = String::new();
    for chunk in out.chunks(3) {
        let b0 = u32::from(chunk[0]);
        let b1 = u32::from(*chunk.get(1).unwrap_or(&0));
        let b2 = u32::from(*chunk.get(2).unwrap_or(&0));
        let n = (b0 << 16) | (b1 << 8) | b2;
        b64.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
        b64.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
        b64.push(if chunk.len() > 1 {
            TABLE[((n >> 6) & 0x3f) as usize] as char
        } else {
            '='
        });
        b64.push(if chunk.len() > 2 {
            TABLE[(n & 0x3f) as usize] as char
        } else {
            '='
        });
    }
    b64
}

#[test]
fn sixel_graphics_places_decoded_png() {
    let mut term = Terminal::new(10, 40);
    term.set_zsh_quirks(false);
    // 2x2 red image via sixel: raster 2x2, color 1 = 100% red, two `~` columns.
    term.write(b"\x1bPq\"1;1;2;2#1;2;100;0;0#1~~\x1b\\");
    let images = term.screen.screen_images();
    assert_eq!(images.len(), 1);
    assert_eq!(images[0].col, 0);
    assert_eq!(images[0].row, 0);
    assert!(images[0].png.starts_with(b"\x89PNG\r\n\x1a\n"));
    // PNG IHDR carries the 2x2 dimensions.
    assert_eq!(&images[0].png[16..20], &[0, 0, 0, 2]);
    assert_eq!(&images[0].png[20..24], &[0, 0, 0, 2]);
}

#[test]
fn iterm2_and_kitty_graphics_place_and_delete_images() {
    let b64 = tiny_png_b64();
    let mut term = Terminal::new(10, 40);
    term.set_zsh_quirks(false);
    term.write(format!("\x1b]1337;File=inline=1:{b64}\x07").as_bytes());
    assert_eq!(term.screen.screen_images().len(), 1);
    term.write(b"\x1b[3;5H");
    let kitty = format!("\x1b_Ga=T,f=100,i=7,c=2,r=1;{b64}\x1b\\");
    term.write(kitty.as_bytes());
    assert_eq!(term.screen.screen_images().len(), 2);
    let placed = &term.screen.screen_images()[1];
    assert_eq!(
        (placed.col, placed.row, placed.cols, placed.rows),
        (4, 2, 2, 1)
    );
    let reply = term.drain_pending();
    assert!(matches!(&reply[0], TermEvent::Response(b) if b.starts_with(b"\x1b_Gi=7;OK")));
    term.write(b"\x1b_Ga=d,i=7\x1b\\");
    assert_eq!(term.screen.screen_images().len(), 1);
}

#[test]
fn bidi_visual_cursor_column_for_rtl_row() {
    let mut term = Terminal::new(2, 12);
    term.set_zsh_quirks(false);
    term.write("שלום".as_bytes());
    assert_eq!(term.screen.cursor_x, 4);
    term.write(b"\x1b[2G");
    assert_eq!(term.screen.cursor_x, 1);
    let visual = term.screen.visual_cursor_col();
    assert_eq!(visual, 3);
}

#[test]
fn kitty_chunked_transfer_and_delete_preserve_other_protocol_images() {
    let b64 = tiny_png_b64();
    let mut term = Terminal::new(10, 40);
    term.set_zsh_quirks(false);
    term.write(format!("\x1b]1337;File=inline=1:{b64}\x07").as_bytes());
    assert_eq!(term.screen.screen_images().len(), 1);
    let split = b64.len() / 2;
    let first = &b64[..split];
    let second = &b64[split..];
    term.write(format!("\x1b_Ga=T,f=100,i=9,m=1;{first}\x1b\\").as_bytes());
    assert_eq!(term.screen.screen_images().len(), 1);
    term.write(format!("\x1b_Gi=9,m=0;{second}\x1b\\").as_bytes());
    assert_eq!(term.screen.screen_images().len(), 2);
    assert_eq!(term.screen.screen_images()[1].kitty_id, Some(9));
    // Deleting all Kitty images leaves iTerm2/Sixel images intact.
    term.write(b"\x1b_Ga=d,i=0\x1b\\");
    assert_eq!(term.screen.screen_images().len(), 1);
    assert_eq!(term.screen.screen_images()[0].kitty_id, None);
    // Repeated placement of the same Kitty id replaces its previous placement.
    term.write(format!("\x1b_Ga=T,f=100,i=3;{b64}\x1b\\").as_bytes());
    term.write(format!("\x1b_Ga=T,f=100,i=3;{b64}\x1b\\").as_bytes());
    let kitty_count = term
        .screen
        .screen_images()
        .iter()
        .filter(|image| image.kitty_id == Some(3))
        .count();
    assert_eq!(kitty_count, 1);
}

#[test]
fn images_follow_scroll_regions_and_are_clamped_on_resize() {
    let mut term = Terminal::new(6, 20);
    term.set_zsh_quirks(false);
    let b64 = tiny_png_b64();
    // Image below a scroll region must stay put while the region scrolls.
    term.write(b"\x1b[5;1H\x1b]1337;File=inline=1;width=2;height=1:");
    term.write(b64.as_bytes());
    term.write(b"\x07");
    term.write(b"\x1b[1;3r\x1b[3;1H\n");
    let image = &term.screen.screen_images()[0];
    assert_eq!(image.row, 4, "image below DECSTBM region should not move");
    term.resize(5, 20);
    assert_eq!(term.screen.screen_images()[0].row, 4);
    assert!(term.screen.screen_images()[0].cols <= 20);
}

#[test]
fn images_survive_scrollback_reflow_and_checkpoint_frames() {
    let mut term = Terminal::new(4, 20);
    term.set_zsh_quirks(false);
    let b64 = tiny_png_b64();
    // Place an image at row 0, then scroll it into history.
    term.write(format!("\x1b[1;1H\x1b]1337;File=inline=1;width=2;height=1:{b64}\x07").as_bytes());
    assert_eq!(term.screen.screen_images().len(), 1);
    let content_id = term.screen.screen_images()[0].image_id;
    term.write(b"line1\r\nline2\r\nline3\r\nline4\r\nline5");
    assert!(
        term.screen.screen_images().is_empty(),
        "image scrolled off the live screen"
    );
    assert!(term.screen.image_bytes(content_id).is_some());
    let scrollback_rows = term.screen.scrollback_lines();
    assert!(scrollback_rows > 0);
    let all = term
        .screen
        .viewport_images(0, scrollback_rows + term.screen.rows);
    let image = all
        .iter()
        .find(|image| image.image_id == content_id)
        .expect("scrollback image visible in virtual history");
    assert_eq!(image.col, 0);

    // Frame projection at the top of history includes the image placement and
    // only carries a content reference, not PNG bytes.
    let theme = crate::frame::FrameTheme {
        fg: (220, 220, 220),
        bg: (30, 30, 30),
        palette: [(0, 0, 0); 16],
    };
    let mut cache = crate::frame::FrameRowCache::new();
    let max_scroll = term.screen.max_scroll_offset(4);
    assert!(max_scroll > 0);
    let frame = crate::frame::build_frame_cached(
        &term.screen,
        crate::frame::FrameView {
            session_id: "s",
            rows: 4,
            cols: 20,
            scroll_offset: max_scroll as u32,
        },
        &theme,
        false,
        1,
        false,
        0,
        &mut cache,
    );
    assert!(
        frame
            .images
            .iter()
            .any(|image| image.image_id == content_id)
    );
    assert!(frame.images.iter().all(|image| image.row < 4));

    // Resize reflow keeps the anchored placement accessible and bounded.
    term.resize(4, 9);
    let all = term
        .screen
        .viewport_images(0, term.screen.scrollback_lines() + 4);
    assert!(all.iter().any(|image| image.image_id == content_id));
    term.resize(4, 20);
    let all = term
        .screen
        .viewport_images(0, term.screen.scrollback_lines() + 4);
    let image = all
        .iter()
        .find(|image| image.image_id == content_id)
        .expect("image survives reflow");
    assert!(image.cols <= 20);
}

#[test]
fn alternate_screen_isolation_and_ed2_ed3_image_lifecycle() {
    let mut term = Terminal::new(4, 20);
    term.set_zsh_quirks(false);
    let b64 = tiny_png_b64();
    term.write(format!("\x1b[1;1H\x1b]1337;File=inline=1;width=2;height=1:{b64}\x07").as_bytes());
    let main_id = term.screen.screen_images()[0].image_id;

    // Alternate screen starts empty and does not leak its images back.
    term.write(b"\x1b[?1049h");
    assert!(term.screen.screen_images().is_empty());
    term.write(format!("\x1b[2;2H\x1b]1337;File=inline=1;width=2;height=1:{b64}\x07").as_bytes());
    assert_eq!(term.screen.screen_images().len(), 1);
    term.write(b"\x1b[?1049l");
    assert_eq!(term.screen.screen_images().len(), 1);
    assert_eq!(term.screen.screen_images()[0].image_id, main_id);

    // Scroll the main image into history, place another on screen.
    term.write(b"\r\n\r\n\r\n\r\n");
    assert!(term.screen.screen_images().is_empty());
    term.write(format!("\x1b[1;3H\x1b]1337;File=inline=1;width=2;height=1:{b64}\x07").as_bytes());
    assert_eq!(term.screen.screen_images().len(), 1);
    // ED 2 clears the live screen placement but keeps scrollback history.
    term.write(b"\x1b[2J");
    assert!(term.screen.screen_images().is_empty());
    let all = term
        .screen
        .viewport_images(0, term.screen.scrollback_lines() + 4);
    assert!(all.iter().any(|image| image.image_id == main_id));
    // ED 3 clears scrollback images and releases unreferenced blobs.
    term.write(b"\x1b[3J");
    let all = term
        .screen
        .viewport_images(0, term.screen.scrollback_lines() + 4);
    assert!(all.is_empty());
    assert!(term.screen.image_bytes(main_id).is_none());
}

#[test]
fn scrollback_trim_releases_scrollback_image_placements() {
    let mut term = Terminal::new(3, 10);
    term.set_zsh_quirks(false);
    term.screen.set_scrollback_limit(1);
    let b64 = tiny_png_b64();
    term.write(format!("\x1b]1337;File=inline=1;width=2;height=1:{b64}\x07").as_bytes());
    let content_id = term.screen.screen_images()[0].image_id;
    for i in 0..8 {
        term.write(format!("line{i}\r\n").as_bytes());
    }
    let all = term
        .screen
        .viewport_images(0, term.screen.scrollback_lines() + 3);
    assert!(all.iter().all(|image| image.image_id != content_id));
    assert!(term.screen.image_bytes(content_id).is_none());
}

#[test]
fn user_scrollback_line_limit_is_fully_retained() {
    // 5000 dense 80-column lines exceed the former 8 MiB byte cap; the
    // configured line count must still be retained in full.
    let mut term = Terminal::new(2, 80);
    term.set_zsh_quirks(false);
    term.screen.set_scrollback_limit(5000);
    let payload = "x".repeat(66);
    for i in 0..5200 {
        term.write(format!("line-{i:04}-{payload}\r\n").as_bytes());
    }
    assert_eq!(
        term.screen.scrollback_lines(),
        5000,
        "configured history lines must be retained in full"
    );
    assert!(term.screen.scrollback_memory_bytes() > 8 * 1024 * 1024);
    let first = term.screen.scrollback_row(0).expect("oldest retained row");
    let first_text: String = first.into_iter().map(|c| c.ch).collect();
    assert!(
        first_text.contains("line-0199-"),
        "oldest retained line present: {first_text}"
    );
    let last = term
        .screen
        .scrollback_row(term.screen.scrollback_lines() - 1)
        .expect("newest retained row");
    let last_text: String = last.into_iter().map(|c| c.ch).collect();
    assert!(
        last_text.contains("line-5197-") || last_text.contains("line-5198-"),
        "recent history present: {last_text}"
    );
}
