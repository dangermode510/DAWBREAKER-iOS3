#include <malloc.h>
#include <stddef.h>
/* Bytes the heap has handed out right now (small blocks + mmapped blocks). Linux only. */
static inline size_t memcheck_heap_bytes(void) { struct mallinfo2 m = mallinfo2(); return m.uordblks + m.hblkhd; }
