// Compile the same worker without linking the backend's curl startup hook.
#[path = "../x11_screen/worker.rs"]
mod screen;

fn main() -> std::io::Result<()> {
  screen::worker(&std::env::args_os().skip(1).collect::<Vec<_>>())
}
