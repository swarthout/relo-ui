use std::{
    env,
    fs::File,
    io::{self, BufRead, BufReader, Read, Write},
    process::ExitCode,
};
fn run() -> Result<ExitCode, String> {
    let mut args = env::args().skip(1);
    let command = args.next().unwrap_or_else(|| "--help".into());
    if ["--help", "-h"].contains(&command.as_str()) {
        println!(
            "Usage: relo {{validate|verify}} [--xml] [--json-lines] [FILE|-]\nJSON reports on stdout. Exit 0 passed, 1 invalid, 2 usage/I/O error.\nPortable validation defers native registration/custom decoding. verify runs mocked chat behavior."
        );
        return Ok(ExitCode::SUCCESS);
    }
    if !["validate", "verify"].contains(&command.as_str()) {
        return Err("Expected validate or verify; use --help".into());
    }
    let (mut xml, mut lines, mut path) = (false, false, None);
    for arg in args {
        match arg.as_str() {
            "--xml" if command == "validate" && !xml => xml = true,
            "--json-lines" if !lines => lines = true,
            "-" if path.is_none() => path = Some(arg),
            p if !p.starts_with('-') && path.is_none() => path = Some(arg),
            _ => return Err("Unsupported or duplicate option".into()),
        }
    }
    if xml && lines {
        return Err("XML cannot be JSON lines".into());
    }
    let reader: Box<dyn Read> = match path.as_deref() {
        None | Some("-") => Box::new(io::stdin()),
        Some(p) => Box::new(File::open(p).map_err(|_| "Could not open input file")?),
    };
    let report = |input: &str| {
        if command == "verify" {
            relo_core::server::verify(input)
        } else {
            relo_core::server::validate(input, xml)
        }
    };
    let mut output = io::stdout().lock();
    let mut valid = true;
    if lines {
        let mut reader = BufReader::new(reader);
        let mut index = 0;
        loop {
            let mut bytes = vec![];
            let count = reader
                .by_ref()
                .take((relo_core::MAX_INPUT_BYTES + 1) as u64)
                .read_until(b'\n', &mut bytes)
                .map_err(|_| "Could not read input")?;
            if count == 0 {
                break;
            }
            let oversized = bytes.len() > relo_core::MAX_INPUT_BYTES;
            let input = String::from_utf8(bytes).map_err(|_| "Input must be UTF-8")?;
            let mut value = report(&input);
            value
                .as_object_mut()
                .unwrap()
                .insert("index".into(), index.into());
            valid &= value["valid"] == true;
            serde_json::to_writer(&mut output, &value).map_err(|_| "Could not write report")?;
            writeln!(output).map_err(|_| "Could not write report")?;
            index += 1;
            if oversized {
                break;
            }
        }
    } else {
        let mut bytes = vec![];
        reader
            .take((relo_core::MAX_INPUT_BYTES + 1) as u64)
            .read_to_end(&mut bytes)
            .map_err(|_| "Could not read input")?;
        let input = String::from_utf8(bytes).map_err(|_| "Input must be UTF-8")?;
        let value = report(&input);
        valid = value["valid"] == true;
        serde_json::to_writer(&mut output, &value).map_err(|_| "Could not write report")?;
        writeln!(output).map_err(|_| "Could not write report")?;
    }
    Ok(if valid {
        ExitCode::SUCCESS
    } else {
        ExitCode::from(1)
    })
}
fn main() -> ExitCode {
    match run() {
        Ok(code) => code,
        Err(e) => {
            eprintln!("relo: {e}");
            ExitCode::from(2)
        }
    }
}
