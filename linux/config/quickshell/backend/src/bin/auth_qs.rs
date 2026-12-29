fn main() -> std::process::ExitCode {
  match qs_backend::xsecurelock::authenticate() {
    Ok(true) => std::process::ExitCode::SUCCESS,
    _ => std::process::ExitCode::FAILURE,
  }
}
