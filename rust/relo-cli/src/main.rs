use std::{
    env,
    fs::File,
    io::{self, Read, Write},
    process::ExitCode,
};

fn run() -> Result<ExitCode, String> {
    let mut xml = false;
    let mut path = None;
    for argument in env::args().skip(1) {
        match argument.as_str() {
            "--xml" if !xml => xml = true,
            "--help" | "-h" => {
                println!(
                    "Usage: relo-validate [--xml] [FILE|-]\n\
                          Reads one JSON envelope (or explicit XML) from a file or stdin.\n\
                          Experimental envelope/XML-structure checks only.\n\
                          Exit: 0 checks passed, 1 validation failed, 2 usage/I/O error."
                );
                return Ok(ExitCode::SUCCESS);
            }
            "-" if path.is_none() => path = Some(argument),
            value if !value.starts_with('-') && path.is_none() => path = Some(argument),
            _ => return Err("Expected one file, stdin (-), or --xml; use --help".into()),
        }
    }
    let reader: Box<dyn Read> = match path.as_deref() {
        None | Some("-") => Box::new(io::stdin()),
        Some(path) => Box::new(File::open(path).map_err(|_| "Could not open input file")?),
    };
    // Read one byte beyond the limit so oversized pipes are rejected without
    // reading them to EOF or allocating unbounded memory.
    let mut bytes = Vec::new();
    reader
        .take((relo_core::MAX_INPUT_BYTES + 1) as u64)
        .read_to_end(&mut bytes)
        .map_err(|_| "Could not read input")?;
    let report = match String::from_utf8(bytes) {
        Ok(input) if xml => relo_core::validate_source(&input),
        Ok(input) => relo_core::validate_document(&input),
        Err(_) => return Err("Input must be UTF-8".into()),
    };
    let mut output = io::stdout().lock();
    serde_json::to_writer(&mut output, &report).map_err(|_| "Could not write report")?;
    writeln!(output).map_err(|_| "Could not write report")?;
    Ok(if report.valid {
        ExitCode::SUCCESS
    } else {
        ExitCode::from(1)
    })
}

fn main() -> ExitCode {
    match run() {
        Ok(code) => code,
        Err(message) => {
            eprintln!("relo-validate: {message}");
            ExitCode::from(2)
        }
    }
}
