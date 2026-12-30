// One PAM conversation per process. Only --password reads stdin.
#include <stdio.h>
#include <sys/resource.h>
#include <pwd.h>
#include <security/pam_appl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int converse(int count, const struct pam_message **messages,
                    struct pam_response **responses, void *data) {
  int *password = data;
  if (count <= 0 || count > PAM_MAX_NUM_MSG) return PAM_CONV_ERR;
  int prompt = -1;
  for (int i = 0; i < count; ++i) {
    int style = messages[i]->msg_style;
    if (password && *password && style == PAM_PROMPT_ECHO_OFF && prompt < 0) {
      prompt = i;
      continue;
    }
    if (style != PAM_TEXT_INFO && style != PAM_ERROR_MSG) return PAM_CONV_ERR;
    if (password) continue;
    // A ready reader can wait indefinitely for a touch.
    if (style == PAM_TEXT_INFO) alarm(0);
    if (write(STDOUT_FILENO, style == PAM_TEXT_INFO ? "F" : "N", 1) != 1)
      return PAM_CONV_ERR;
  }
  *responses = calloc(count, sizeof(**responses));
  if (!*responses) return PAM_BUF_ERR;
  if (prompt >= 0) {
    char line[PAM_MAX_RESP_SIZE + 1] = {0};
    *password = 0;
    if (fgets(line, sizeof line, stdin)) {
      size_t n = strcspn(line, "\n");
      if (n && line[n] == '\n') (*responses)[prompt].resp = strndup(line, n);
    }
    explicit_bzero(line, sizeof line);
    if (!(*responses)[prompt].resp) {
      free(*responses);
      *responses = NULL;
      return PAM_CONV_ERR;
    }
  }
  return PAM_SUCCESS;
}

int main(int argc, char **argv) {
  if (argc != 2) return 1;
  alarm(20);
  struct passwd *pw = getpwuid(getuid());
  if (!pw || !pw->pw_name[0]) return 1;
  char *user = strdup(pw->pw_name);
  if (!user) return 1;
  int password = strcmp(argv[1], "--password") == 0;
  int pending = password;
  if (password) {
    setrlimit(RLIMIT_CORE, &(struct rlimit){0, 0});
    setbuf(stdin, NULL);
  }
  struct pam_conv conversation = {converse, password ? &pending : NULL};
  pam_handle_t *pam = NULL;
  int status = password ? pam_start("system-local-login", user, &conversation, &pam)
                        : pam_start_confdir("qs-fingerprint", user, &conversation, argv[1], &pam);
  if (status != PAM_SUCCESS) return 1;
  status = pam_set_item(pam, PAM_RUSER, user);
  if (status == PAM_SUCCESS) status = pam_set_item(pam, PAM_TTY,
      getenv("WAYLAND_DISPLAY") ? getenv("WAYLAND_DISPLAY") : getenv("DISPLAY"));
  if (status == PAM_SUCCESS) status = pam_authenticate(pam, PAM_DISALLOW_NULL_AUTHTOK);
  // Only a scanner outage is retryable. Never retry an account denial.
  int unavailable = status == PAM_AUTHINFO_UNAVAIL;
  int limit = status == PAM_MAXTRIES;
  alarm(20);
  if (status == PAM_SUCCESS) status = pam_acct_mgmt(pam, 0);
  const void *identity = NULL;
  int matched = !pending && status == PAM_SUCCESS && pam_get_item(pam, PAM_USER, &identity) == PAM_SUCCESS
                && identity && strcmp(identity, user) == 0;
  free(user);
  if (pam_end(pam, status) != PAM_SUCCESS) return 1;
  if (unavailable) return 2;
  if (limit) return 3;
  return matched ? 0 : 1;
}
