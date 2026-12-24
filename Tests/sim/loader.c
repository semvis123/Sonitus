// Inserted into the simulator's processes, only does something in SpringBoard: loads the test, which loads the tweak
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
__attribute__((constructor)) static void load(void) {
	if (strcmp(getprogname(), "SpringBoard")) return;
	FILE *log = fopen(DIR "/cc.log", "a");
	int ok = dlopen(DIR "/springboard.dylib", RTLD_NOW) != NULL;
	if (log) { fprintf(log, "%s\n", ok ? "in SpringBoard" : dlerror()); fclose(log); }
}
