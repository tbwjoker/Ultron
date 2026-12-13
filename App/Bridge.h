#include "tailscale.h"
extern int ZhaoxiQuiet(int sd);
extern int ZhaoxiPing(int sd, const char *ip);
extern int ZhaoxiRequest(int node, const char *input, char **output);
extern void ZhaoxiEnd(int stream);
extern int ZhaoxiAlive(int stream);
extern void ZhaoxiReset(int sd);
