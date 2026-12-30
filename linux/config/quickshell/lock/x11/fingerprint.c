// Small Linux-PAM adapter for the concurrent fingerprint conversation.
// stdin is closed to input. Only the process exit status authorizes a match.
#include <pwd.h>
#include <security/pam_appl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int converse(int count, const struct pam_message **messages,
                    struct pam_response **responses, void *unused) {
  (void)unused;
  if (count <= 0 || count > PAM_MAX_NUM_MSG) return PAM_CONV_ERR;
  for (int i = 0; i < count; ++i) {
    int style = messages[i]->msg_style;
    if (style != PAM_TEXT_INFO && style != PAM_ERROR_MSG) return PAM_CONV_ERR;
    // A ready reader can wait indefinitely for a touch.
    if (style == PAM_TEXT_INFO) alarm(0);
    if (write(STDOUT_FILENO, style == PAM_TEXT_INFO ? "F" : "N", 1) != 1)
      return PAM_CONV_ERR;
  }
  *responses = calloc(count, sizeof(**responses));
  return *responses ? PAM_SUCCESS : PAM_BUF_ERR;
}

int main(int argc, char **argv) {
  if (argc != 2) return 1;
  alarm(20);
  struct passwd *pw = getpwuid(getuid());
  if (!pw || !pw->pw_name[0]) return 1;
  char *user = strdup(pw->pw_name);
  if (!user) return 1;
  struct pam_conv conversation = {converse, NULL};
  pam_handle_t *pam = NULL;
  int status = pam_start_confdir("qs-fingerprint", user, &conversation, argv[1], &pam);
  if (status != PAM_SUCCESS) return 1;
  status = pam_set_item(pam, PAM_RUSER, user);
  if (status == PAM_SUCCESS) status = pam_set_item(pam, PAM_TTY, getenv("DISPLAY"));
  if (status == PAM_SUCCESS) status = pam_authenticate(pam, PAM_DISALLOW_NULL_AUTHTOK);
  // Only a scanner outage is retryable. Never retry an account denial.
  int unavailable = status == PAM_AUTHINFO_UNAVAIL;
  alarm(20);
  if (status == PAM_SUCCESS) status = pam_acct_mgmt(pam, 0);
  const void *identity = NULL;
  int matched = status == PAM_SUCCESS && pam_get_item(pam, PAM_USER, &identity) == PAM_SUCCESS
                && identity && strcmp(identity, user) == 0;
  free(user);
  if (pam_end(pam, status) != PAM_SUCCESS) return 1;
  if (unavailable) return 2;
  return matched ? 0 : 1;
}
