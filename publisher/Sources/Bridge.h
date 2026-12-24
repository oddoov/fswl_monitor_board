#include <sys/types.h>
int begin_prompt(const char *path);
void answer_prompt(int fd, pid_t ssh, const char *password);
