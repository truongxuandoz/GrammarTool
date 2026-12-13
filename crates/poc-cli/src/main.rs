use grammar_engine::GrammarEngine;
use std::thread;
use std::time::{Duration, Instant};
use win_uia::UiaReader;

fn main() {
    println!("=========================================================");
    println!("  GrammarTool PoC (Step 1: Windows UIA + harper-core)");
    println!("=========================================================");
    println!("Hay mo Word, Notepad, hoac trinh duyet Web va go tieng Anh.");
    println!("Nhan Ctrl+C de thoat.\n");

    let mut engine = GrammarEngine::new();
    let reader = match UiaReader::new() {
        Ok(r) => r,
        Err(err) => {
            eprintln!("Loi khoi tao Windows UI Automation: {err}");
            return;
        }
    };

    let mut last_text = String::new();
    let mut last_control = String::new();

    loop {
        match reader.read_focused_text() {
            Ok(Some(ctx)) => {
                let control_id = format!("{} [{}]", ctx.control_name, ctx.class_name);

                if ctx.text != last_text || control_id != last_control {
                    last_text = ctx.text.clone();
                    last_control = control_id.clone();

                    if ctx.text.trim().is_empty() {
                        continue;
                    }

                    let start = Instant::now();
                    let issues = engine.check(&ctx.text);
                    let elapsed = start.elapsed();

                    println!("---------------------------------------------------------");
                    println!("App/Control : {control_id}");
                    println!(
                        "TextPattern : {} | Check time: {:.2} ms | Issues: {}",
                        if ctx.supports_exact_rects() {
                            "Yes (exact word rects)"
                        } else {
                            "No (ValuePattern fallback)"
                        },
                        elapsed.as_secs_f64() * 1000.0,
                        issues.len()
                    );

                    if issues.is_empty() {
                        println!("  -> Khong phat hien loi ngu phap.");
                    } else {
                        let max_show = 20;
                        for (idx, issue) in issues.iter().take(max_show).enumerate() {
                            let rects = ctx.get_span_rects(issue.char_start, issue.char_end);
                            println!(
                                "  {}. [{}] \"{}\" ({}..{})",
                                idx + 1,
                                issue.kind,
                                issue.original_text,
                                issue.char_start,
                                issue.char_end
                            );
                            println!("     Ly do  : {}", issue.message);
                            if !issue.suggestions.is_empty() {
                                println!("     Goi y  : {}", issue.suggestions.join(", "));
                            }
                            if rects.is_empty() {
                                println!(
                                    "     Toa do : (control rect) x={:.0}, y={:.0}, w={:.0}, h={:.0}",
                                    ctx.control_rect.x,
                                    ctx.control_rect.y,
                                    ctx.control_rect.width,
                                    ctx.control_rect.height
                                );
                            } else {
                                for r in rects {
                                    println!(
                                        "     Toa do : x={:.0}, y={:.0}, w={:.0}, h={:.0}",
                                        r.x, r.y, r.width, r.height
                                    );
                                }
                            }
                        }
                        if issues.len() > max_show {
                            println!("  ... (va {} loi khac)", issues.len() - max_show);
                        }
                    }
                }
            }
            Ok(None) => {}
            Err(err) => {
                eprintln!("UIA warning: {err}");
            }
        }

        thread::sleep(Duration::from_millis(400));
    }
}
