fn main() {
  let args: Vec<_> = std::env::args().skip(1).collect();
  match qs_backend::greeter::run(&args) {
    Ok(value) => println!("{value}"),
    Err(_) => std::process::exit(1),
  }
}
