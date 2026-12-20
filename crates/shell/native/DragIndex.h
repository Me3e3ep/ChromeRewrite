// B removes the dragged tab before inserting it in the destination.
#ifndef SHELL_DRAG_INDEX_H
#define SHELL_DRAG_INDEX_H
#include <stddef.h>
#include <string.h>
static inline size_t shell_insertion_index(const double *centers, const char *const *ids,
    size_t count, const char *dragged, int same_window, double x) {
    size_t index=0;
    for (size_t i=0;i<count;i++) {
        if (same_window && strcmp(ids[i],dragged)==0) continue;
        if (centers[i]<x) index++;
    }
    return index;
}
#endif
