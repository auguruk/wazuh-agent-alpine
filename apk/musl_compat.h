/*
 * musl compatibility shims for building the Wazuh agent on Alpine Linux.
 * Provides glibc-only interfaces used by Wazuh's data_provider:
 *   getpwent_r, fgetpwent_r, getgrent_r, fgetgrent_r, pread64/off64_t, _PATH_UTMPX.
 * The *_r functions wrap musl's non-reentrant versions and copy the result into the
 * caller's buffer (Wazuh serialises these calls, so this is safe for its use).
 * SPDX-License-Identifier: GPL-2.0-only
 */
#ifndef WAZUH_MUSL_COMPAT_H
#define WAZUH_MUSL_COMPAT_H

#include <errno.h>
#include <grp.h>
#include <pwd.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

#ifndef _PATH_UTMPX
#define _PATH_UTMPX "/var/run/utmp"
#endif

#ifndef off64_t
#define off64_t off_t
#endif
#ifndef pread64
#define pread64 pread
#endif

/* Copy a string into buf at *pos; returns the copy or NULL if it does not fit. */
static inline char* wz_musl_strcp(const char* s, char* buf, size_t buflen, size_t* pos)
{
    size_t n;
    char* d;
    if (s == NULL) s = "";
    n = strlen(s) + 1;
    if (*pos + n > buflen) return NULL;
    d = buf + *pos;
    memcpy(d, s, n);
    *pos += n;
    return d;
}

static inline int wz_musl_copy_pw(const struct passwd* p, struct passwd* pwd, char* buf, size_t buflen, struct passwd** result)
{
    size_t pos = 0;
    *result = NULL;
    if (p == NULL) return errno ? errno : ENOENT;
    *pwd = *p;
    if (!(pwd->pw_name = wz_musl_strcp(p->pw_name, buf, buflen, &pos)) ||
        !(pwd->pw_passwd = wz_musl_strcp(p->pw_passwd, buf, buflen, &pos)) ||
        !(pwd->pw_gecos = wz_musl_strcp(p->pw_gecos, buf, buflen, &pos)) ||
        !(pwd->pw_dir = wz_musl_strcp(p->pw_dir, buf, buflen, &pos)) ||
        !(pwd->pw_shell = wz_musl_strcp(p->pw_shell, buf, buflen, &pos)))
        return ERANGE;
    *result = pwd;
    return 0;
}

static inline int wz_musl_copy_gr(const struct group* g, struct group* grp, char* buf, size_t buflen, struct group** result)
{
    size_t pos, n = 0, i;
    char** mem;
    *result = NULL;
    if (g == NULL) return errno ? errno : ENOENT;
    if (g->gr_mem) while (g->gr_mem[n]) n++;
    /* member pointer array first, pointer-aligned */
    pos = (sizeof(char*) - ((uintptr_t)buf % sizeof(char*))) % sizeof(char*);
    if (pos + (n + 1) * sizeof(char*) > buflen) return ERANGE;
    mem = (char**)(void*)(buf + pos);
    pos += (n + 1) * sizeof(char*);
    *grp = *g;
    if (!(grp->gr_name = wz_musl_strcp(g->gr_name, buf, buflen, &pos)) ||
        !(grp->gr_passwd = wz_musl_strcp(g->gr_passwd, buf, buflen, &pos)))
        return ERANGE;
    for (i = 0; i < n; i++)
        if (!(mem[i] = wz_musl_strcp(g->gr_mem[i], buf, buflen, &pos))) return ERANGE;
    mem[n] = NULL;
    grp->gr_mem = mem;
    *result = grp;
    return 0;
}

static inline int getpwent_r(struct passwd* pwd, char* buf, size_t buflen, struct passwd** result)
{
    errno = 0;
    return wz_musl_copy_pw(getpwent(), pwd, buf, buflen, result);
}

static inline int fgetpwent_r(FILE* stream, struct passwd* pwd, char* buf, size_t buflen, struct passwd** result)
{
    errno = 0;
    return wz_musl_copy_pw(fgetpwent(stream), pwd, buf, buflen, result);
}

static inline int getgrent_r(struct group* grp, char* buf, size_t buflen, struct group** result)
{
    errno = 0;
    return wz_musl_copy_gr(getgrent(), grp, buf, buflen, result);
}

static inline int fgetgrent_r(FILE* stream, struct group* grp, char* buf, size_t buflen, struct group** result)
{
    errno = 0;
    return wz_musl_copy_gr(fgetgrent(stream), grp, buf, buflen, result);
}

#endif /* WAZUH_MUSL_COMPAT_H */
