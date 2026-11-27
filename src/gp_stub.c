#include "syscfg.h"

TBOOLEAN interactive = FALSE;
TBOOLEAN noinputfiles = FALSE;
TBOOLEAN reading_from_dash = FALSE;
TBOOLEAN ctrlc_flag = FALSE;
int initialisation_state = 0;

void interrupt_setup(void) {}
void gp_expand_tilde(char **) {}
