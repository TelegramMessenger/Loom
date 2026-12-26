#![forbid(unsafe_code)]

mod check_command;

use std::{
    env, fs,
    io::{self, Write},
    process::ExitCode,
};

fn main() -> ExitCode {
    let args: Vec<_> = env::args().skip(1).collect();
    match args.as_slice() {
        [cmd, args @ ..] if cmd == "lsp" => {
            use loom_tools::{
                arguments::{Arguments, OPTIONS},
                lsp::server::Server,
            };
            let configured = (|| {
                let parsed = Arguments::parse("lsp", args, OPTIONS, &["--stdio"])?;
                parsed.require("lsp", 0..=0)?;
                parsed.environment()
            })();
            let mut server = Server::default();
            match configured {
                Err(e) => {
                    eprintln!("{e}");
                    return ExitCode::from(2);
                }
                Ok(config) => {
                    server.environment = config.env;
                    if let Some((Some(path), source)) = config.prelude {
                        server.bind_prelude(source, &path)
                    }
                }
            }
            ExitCode::from(
                loom_tools::lsp::stream::serve(io::stdin(), io::stdout().lock(), server)
                    .unwrap_or(1),
            )
        }

        [cmd, args @ ..] if cmd == "check" => check_command::run(args),
        [cmd, args @ ..] if cmd == "docs" => {
            use loom_tools::docs::{lookup, quote, topics};
            let json = args.iter().any(|s| s == "--json");
            let topic = args
                .iter()
                .filter(|s| *s != "--json")
                .map(String::as_str)
                .collect::<Vec<_>>()
                .join(" ");
            if topic.is_empty() {
                let topics = topics();
                if json {
                    println!(
                        "{{\"ok\":true,\"topics\":[{}]}}",
                        topics
                            .iter()
                            .map(|t| quote(t))
                            .collect::<Vec<_>>()
                            .join(",")
                    );
                } else {
                    println!("topics: {}", topics.join(", "));
                }
                return ExitCode::SUCCESS;
            }
            if let Some(text) = lookup(&topic) {
                if json {
                    println!(
                        "{{\"ok\":true,\"text\":{},\"topic\":{}}}",
                        quote(&text),
                        quote(&topic)
                    );
                } else {
                    print!("{text}");
                    if !text.is_empty() && !text.ends_with('\n') {
                        println!();
                    }
                }
                ExitCode::SUCCESS
            } else {
                let error = format!(
                    "nothing named {topic} in the docs; \"search {topic}\" finds lines that mention it. Topics: {}; also a view, modifier or function name, \"<topic> <heading>\" or \"search <words>\"",
                    topics().join(", ")
                );
                if json {
                    println!("{{\"error\":{},\"ok\":false}}", quote(&error));
                } else {
                    eprintln!("{error}");
                }
                ExitCode::FAILURE
            }
        }
        [cmd, path] if cmd == "fmt" => match fs::read_to_string(path).and_then(|source| {
            io::stdout().lock().write_all(
                loom_tools::formatter::format(&source, "    ", 1)
                    .0
                    .as_bytes(),
            )
        }) {
            Ok(()) => ExitCode::SUCCESS,
            Err(error) => {
                eprintln!("{path}: {error}");
                ExitCode::FAILURE
            }
        },
        _ => {
            eprintln!("usage: loom-tools fmt <file>");
            ExitCode::from(2)
        }
    }
}
