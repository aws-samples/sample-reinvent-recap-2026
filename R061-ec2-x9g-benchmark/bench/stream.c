// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
/*
 * STREAM-style memory bandwidth test: the four kernels of John McCalpin's STREAM
 * (Copy, Scale, Add, Triad) written from scratch for this demo. It is not the official
 * STREAM program, so its numbers are not "STREAM results" and are for comparing two
 * instances side by side only.
 *
 * Usage: ./stream [elements] [repeats]   prints "<Kernel> <best MB/s>" per kernel.
 * MB/s counts bytes read + written per element, like STREAM (Copy and Scale move
 * 2 doubles, Add and Triad move 3). The first repeat warms up and is not counted.
 */
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec * 1e-9;
}

int main(int argc, char **argv) {
    long n = argc > 1 ? atol(argv[1]) : 100000000L;
    int reps = argc > 2 ? atoi(argv[2]) : 10;
    if (n < 1000000L || reps < 2) {
        fprintf(stderr, "need at least 1000000 elements and 2 repeats\n");
        return 2;
    }
    double *a = malloc((size_t)n * sizeof(double));
    double *b = malloc((size_t)n * sizeof(double));
    double *c = malloc((size_t)n * sizeof(double));
    if (!a || !b || !c) {
        fprintf(stderr, "out of memory for 3 x %ld doubles\n", n);
        return 1;
    }
    for (long j = 0; j < n; j++) { a[j] = 1.0; b[j] = 2.0; c[j] = 0.0; }

    const double s = 3.0;
    const char *names[4] = {"Copy", "Scale", "Add", "Triad"};
    const double bytes[4] = {16.0 * n, 16.0 * n, 24.0 * n, 24.0 * n};
    double best[4] = {1e30, 1e30, 1e30, 1e30};
    double t;

    for (int k = 0; k < reps; k++) {
        t = now(); for (long j = 0; j < n; j++) c[j] = a[j];             t = now() - t;
        if (k > 0 && t < best[0]) best[0] = t;
        t = now(); for (long j = 0; j < n; j++) b[j] = s * c[j];         t = now() - t;
        if (k > 0 && t < best[1]) best[1] = t;
        t = now(); for (long j = 0; j < n; j++) c[j] = a[j] + b[j];      t = now() - t;
        if (k > 0 && t < best[2]) best[2] = t;
        t = now(); for (long j = 0; j < n; j++) a[j] = b[j] + s * c[j];  t = now() - t;
        if (k > 0 && t < best[3]) best[3] = t;
    }
    /* Read the arrays so the compiler cannot drop the loops. */
    fprintf(stderr, "check %.1f %.1f %.1f\n", a[n / 2], b[n / 3], c[n - 1]);
    for (int i = 0; i < 4; i++) printf("%s %.1f\n", names[i], 1e-6 * bytes[i] / best[i]);
    free(a); free(b); free(c);
    return 0;
}
