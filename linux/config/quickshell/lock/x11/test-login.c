// Private bus fixture: never emit sleep signals on the host system bus.
#include <assert.h>
#include <signal.h>
#include <systemd/sd-bus.h>
#include <unistd.h>

static const char *path = "/org/freedesktop/login1";
static const char *manager = "org.freedesktop.login1.Manager";
static int sleeping;
static volatile sig_atomic_t request;

static void transition(int signal) { request = signal; }

static int inhibit(sd_bus_message *message, void *data, sd_bus_error *error) {
  return sd_bus_reply_method_return(message, "h", STDIN_FILENO);
}

static const sd_bus_vtable table[] = {
  SD_BUS_VTABLE_START(0),
  SD_BUS_PROPERTY("PreparingForSleep", "b", NULL, 0, 0),
  SD_BUS_METHOD("Inhibit", "ssss", "h", inhibit, SD_BUS_VTABLE_UNPRIVILEGED),
  SD_BUS_VTABLE_END
};

int main(void) {
  sd_bus *bus = NULL;
  assert(sd_bus_open_user(&bus) >= 0);
  assert(sd_bus_add_object_vtable(bus, NULL, path, manager, table, &sleeping) >= 0);
  assert(sd_bus_request_name(bus, "org.freedesktop.login1", 0) >= 0);
  signal(SIGUSR1, transition);
  signal(SIGUSR2, transition);
  for (;;) {
    if (request) {
      sleeping = request == SIGUSR1;
      request = 0;
      assert(sd_bus_emit_signal(bus, path, manager, "PrepareForSleep", "b", sleeping) >= 0);
    }
    int result = sd_bus_process(bus, NULL);
    if (result < 0) return 1;
    if (!result) sd_bus_wait(bus, 100000);
  }
}
