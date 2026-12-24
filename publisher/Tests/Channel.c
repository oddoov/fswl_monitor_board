#include "../Sources/Bridge.h"
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <string.h>
#include <unistd.h>
#include <assert.h>
int main(int argc, char **argv) {
    assert(argc == 3);
    setenv("FUTSU_PROMPT", argv[2], 1);
    int fd = begin_prompt(argv[2]);
    assert(fd >= 0);
    int channel[2];
    assert(pipe(channel) == 0);
    pid_t proc = fork();
    assert(proc >= 0);
    if (!proc) {
        close(channel[0]);
        dup2(channel[1],STDOUT_FILENO);
        execl(argv[1],argv[1],"demo's password: ",NULL);
        _exit(2);
    }
    close(channel[1]);
    answer_prompt(fd, getpid(), "dummy test");
    close(fd);
    int status = 0;
    waitpid(proc, &status, 0);
    char out[100] = {0};
    assert(read(channel[0],out,sizeof(out)) == 10 && strcmp(out,"dummy test")==0);
    puts("PASS one-use prompt");
}
