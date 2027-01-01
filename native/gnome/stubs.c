// Calls to GTK go through here, so that Kiln needs none of it until a window opens. For every function in `names.h` there
// is one with the same name that jumps to the real one, once `find_gtk` knows where that is. `names.sh` writes that list.
#include "gnome.h"
#if HAS_GTK
#include <dlfcn.h>

#define X(i, name) #name,
static const char *const names[] = {
#include "names.h"
};
#undef X
#define COUNT (sizeof names / sizeof *names)
__attribute__((visibility("hidden"))) void *kiln_gtk_found[COUNT + 1];

#if defined(__aarch64__)
#define X(i, name) __asm__(".text\n.p2align 2\n.globl " #name "\n.hidden " #name "\n.type " #name ", %function\n" #name ":\nadrp x16, kiln_gtk_found+8*" #i "\nldr x16, [x16, :lo12:kiln_gtk_found+8*" #i "]\nbr x16\n");
#elif defined(__x86_64__)
#define X(i, name) __asm__(".text\n.p2align 4\n.globl " #name "\n.hidden " #name "\n.type " #name ", @function\n" #name ":\njmp *kiln_gtk_found+8*" #i "(%rip)\n");
#endif
#include "names.h"
#undef X

bool ready;

const char *find_gtk(void) {
    static char why[200];
    void *lib = dlopen("libadwaita-1.so.0", RTLD_NOW | RTLD_GLOBAL);
    if (!lib) return "a window needs GTK 4.14 and libadwaita 1.5, and they are not on this computer; `kiln render` needs neither";
    for (size_t i = 0; i < COUNT; i++) if (!(kiln_gtk_found[i] = dlsym(lib, names[i]))) {
        snprintf(why, sizeof why, "a window needs GTK 4.14 and libadwaita 1.5 or newer; the ones on this computer have no `%s`", names[i]);
        return why;
    }
    return NULL;
}
#endif
