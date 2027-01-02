#!/bin/sh
# Try bashowl: it shows what a command will do while you type it, before you press Enter.
#
#     bash try-bashowl.sh              open a practice shell in a folder of sample files
#     bash try-bashowl.sh --install    keep it, for your own user only
#
# Trying it installs nothing, needs no root, and does not touch your files or your settings.
# This one file holds the whole program: the C source, the bash source, and a ready-made copy of the
# plugin for 64-bit PCs, which is used only if you have no C compiler.
# Licence: GPL-3.0-or-later. "make try" in the project folder builds this file.

[ -n "$BASH_VERSION" ] || exec bash "$0" "$@"          # in case it was started with a plain "sh"

say()  { printf '%s\n' "$@"; }
fail() { say "$@" >&2; exit 1; }

# ---- What is inside ---------------------------------------------------------------------------------

file_c() { cat <<'END_OF_THIS_PART'
/*
 * bashowl.c - draws a live preview under the bash prompt.
 *
 * Bash gives scripts no way to run something on every keystroke, so this is a small plugin that bash
 * loads into itself with "enable -f". It uses hooks that readline, bash's line editor, offers:
 *
 *   rl_getc_function        waits for a key. We wait for a key or for a finished preview.
 *   rl_redisplay_function   runs whenever the line is drawn. We let readline draw it, then add rows below.
 *
 * The second hook is in place only while bash is waiting for keys. If readline finds it set while it is
 * starting up, or when TERM changes, it does not read what the terminal can do, and long lines break.
 *
 * The preview is worked out in a forked copy of the shell, so typing never waits for it, and the copy
 * sees the same folder, variables, aliases and options as the real one.
 *
 * Only names exported by the bash program are used, so no bash headers are needed to build this.
 */
#define _GNU_SOURCE
#define _FILE_OFFSET_BITS 64    /* or stat() fails for some files on 32-bit systems */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/xattr.h>
#include <sys/wait.h>
#include <unistd.h>
#include <wchar.h>
#include <wctype.h>

/* ---- What we borrow from bash and readline ---- */
typedef struct word_desc { char *word; int flags; } WORD_DESC;
typedef struct word_list { struct word_list *next; WORD_DESC *word; } WORD_LIST;
struct builtin { char *name; int (*function)(WORD_LIST *); int flags; char *const *long_doc; const char *short_doc; char *handle; };

extern char *rl_line_buffer;
extern int rl_end, rl_point, rl_readline_state, _rl_vis_botlin, _rl_last_v_pos;
extern FILE *rl_outstream, *rl_instream;
extern void (*rl_redisplay_function)(void), rl_redisplay(void), rl_get_screen_size(int *, int *);
extern int (*rl_getc_function)(FILE *), rl_getc(FILE *), (*rl_signal_event_hook)(void), rl_pending_signal(void);
extern void rl_check_signals(void), (*rl_deprep_term_function)(void), rl_deprep_terminal(void);
extern void *rl_attempted_completion_function;
extern char *current_prompt_string, *ps1_prompt;
extern char **history_tokenize(const char *);
extern int history_expand(const char *, char **), history_expansion, expand_aliases;
extern char *alias_expand(const char *);
extern void *make_new_array_variable(char *), *bind_array_element(void *, intmax_t, char *, int), *xmalloc(size_t);
extern int parse_and_execute(char *, const char *, int), subshell_environment;
extern void without_job_control(void), restore_original_signals(void), setifs(void *);
extern int change_flag(int, int), function_trace_mode, error_trace_mode, unbound_vars_is_error, place_keywords_in_env;
extern void *find_function(const char *);
extern void *shell_variables, *global_variables, *find_variable(const char *), *bind_variable(const char *, char *, int);
extern int variable_context;
extern char *get_string_value(const char *);
extern int legal_number(const char *, intmax_t *);
extern char ***all_shell_variables(void), ***all_exported_variables(void);   /* each of them starts with its name */
extern int unbind_variable(const char *);
extern WORD_DESC *make_word(const char *);
extern WORD_LIST *make_word_list(WORD_DESC *, WORD_LIST *), *expand_words(WORD_LIST *);

#define SEARCHING 0x180          /* readline is searching the history */
#define MORE_INPUT 0x40          /* readline is in the middle of a key that sends several bytes, such as Alt-C or F5 */
#define EVAL_FLAGS (0x1 | 0x4)   /* not interactive, and keep out of the history */
#define ROWS 7
#define ROW_BYTES 1024

static int enabled, job = -1, nrows, stale, drawn, strict;
static pid_t worker;
static char *home, *source, *engine, *commands;    /* the folder of engine.bash, its path and its text, and the commands that have a rule: /cp/mv/rm/ */
static char *kinds;                                /* every command in commands.txt with its kind: /ls 4/mv 1/ */
static struct stat seen;                           /* engine.bash as it was when we read it */
static char row[ROWS][ROW_BYTES], tint[ROWS], *last, inbox[65536];
static size_t have;

static char *copy(const char *s) { return strcpy(xmalloc(strlen(s) + 1), s); }

/* ---- Working out a preview, away from the keyboard ---- */

/* The line as bash will really see it, after !history and aliases. */
static char *resolve(const char *line) {
  char *a = copy(line), *b = NULL;
  if (history_expansion && strchr(a, '!')) {
    int r = history_expand(a, &b);
    if (r < 0 || r == 2 || !b) { free(a); return copy(""); }
    free(a); a = b;
  }
  if (expand_aliases && (b = alias_expand(a))) { free(a); a = b; }
  return a;
}

static int is_rule(const struct dirent *e) { size_t n = strlen(e->d_name); return n > 5 && *e->d_name != '.' && !strcmp(e->d_name + n - 5, ".bash"); }

/* Keeps the name and the kind from each line of commands.txt. */
static char *read_kinds(const char *dir) {
  char *path = NULL, *line = NULL, *list = NULL, *end; size_t room = 0, size = 0, n; int any = 0; FILE *f = NULL, *out;
  if (asprintf(&path, "%s/commands.txt", dir) > 0) { f = fopen(path, "re"); free(path); }
  if (!f) return NULL;
  if ((out = open_memstream(&list, &size))) {
    fputc('/', out);
    while (getline(&line, &room, f) > 0) {          /* no sscanf: a plugin built with a new C library would then not load on an older system */
      n = strcspn(line, " "); end = line + n + strspn(line + n, " ");
      if (*line != '#' && n && *end >= '1' && *end <= '5') { fprintf(out, "%.*s %c/", (int)n, line, *end); any = 1; }
    }
    fclose(out);
  }
  free(line); fclose(f);
  if (!any) { free(list); return NULL; }
  return list;
}

/* Reads engine.bash, commands.txt, and the names of the rules in the folder next to it. Only the copies of the shell run any of it, so that its
 * functions never show up in the real one, and a copy opens only the rules it needs. The folder is kept as a full path: with a
 * relative one, "cd" would lead to the rules of somebody else. */
static int read_engine(const char *path) {
  const char *name = strrchr(path, '/'); char *dir = name ? strndup(path, name - path + 1) : strdup("./"), *full = realpath(dir, NULL);
  char *where = NULL, *file = NULL, *text = NULL, *list = NULL, *all = NULL; size_t room = 0, size = 0; ssize_t n = -1; int i, rules = 0;
  struct stat st; struct dirent **e = NULL; FILE *f, *out;
  name = name ? name + 1 : path;
  if (full && asprintf(&file, "%s/%s", full, name) > 0 && (f = fopen(file, "re"))) {
    if (!fstat(fileno(f), &st)) n = getdelim(&text, &room, 0, f);
    fclose(f);
  }
  if (n > 0 && asprintf(&where, "%s/rules", full) > 0) rules = scandir(where, &e, is_rule, alphasort);
  if (rules > 0 && (out = open_memstream(&list, &size))) {
    fputc('/', out);
    for (i = 0; i < rules; i++) fprintf(out, "%.*s/", (int)strlen(e[i]->d_name) - 5, e[i]->d_name);
    fclose(out);
  }
  for (i = 0; i < rules; i++) free(e[i]);
  free(e); free(dir); free(where);
  if (size) all = read_kinds(full);
  if (!all) { free(full); free(file); free(text); free(list); return 0; }
  free(home); free(source); free(engine); free(commands); free(kinds);
  kinds = all; home = full; source = file; engine = text; commands = list; seen = st;
  return 1;
}

/* After an update, the engine we hold and the rules on disk may no longer belong together. */
static int outdated(void) {
  struct stat st;
  return stat(source, &st) || st.st_ino != seen.st_ino || st.st_size != seen.st_size || st.st_mtim.tv_sec != seen.st_mtim.tv_sec || st.st_mtim.tv_nsec != seen.st_mtim.tv_nsec;
}

/* The kind of a command, as in commands.txt, or 0 for one that is not in it. */
static int kind_of(const char *w, size_t len) {
  char name[NAME_MAX + 3]; const char *at;
  if (!kinds || !len || len > NAME_MAX || memchr(w, '/', len) || memchr(w, ' ', len)) return 0;
  snprintf(name, sizeof name, "/%.*s ", (int)len, w);
  return (at = strstr(kinds, name)) ? at[len + 2] - '0' : 0;
}

/* Cheap check, so that most lines never start a worker at all: one command that only reads, with nothing in the line that could do more. */
static int worth_a_look(const char *s) {
  char name[NAME_MAX + 1]; size_t n;
  s += strspn(s, " \t");
  if (!*s) return 0;
  n = strcspn(s, " \t");
  if (n > NAME_MAX || strpbrk(s, ";&|<>()`\n") || strstr(s, "${") || kind_of(s, n) != 4) return 1;
  snprintf(name, sizeof name, "%.*s", (int)n, s);
  return find_function(name) || strstr("/file/jobs/less/ss/", name);    /* these four can do more with some options */
}

static int name_char(int c) { return c == '_' || (c >= '0' && c <= '9') || ((c | 32) >= 'a' && (c | 32) <= 'z'); }

/* Reads a word the way bash would. Returns 0 if it is safe to expand, 1 if expanding it would run code
 * or needs something we cannot know, 2 if a quote is still open. Names one variable that is empty. */
static int vet(const char *w, char *blank, size_t room) {
  int quote = 0, digits = 0, range = 0; const char *s;
  if (*w && strchr(";&|<>()", *w)) return 1;
  for (s = w; *s; s++) {
    if (quote == '\'') { if (*s == '\'') quote = 0; continue; }
    if (quote == 'C') { if (*s == '\\' && s[1]) s++; else if (*s == '\'') quote = 0; continue; }
    if (*s == '\\') { if (!s[1]) return 2; s++; continue; }
    if (*s == '"') { quote = quote ? 0 : '"'; continue; }
    if (!quote && *s == '\'') { quote = '\''; continue; }
    if (*s == '`') return 1;
    if (!quote && (*s == '<' || *s == '>') && s[1] == '(') return 1;
    if (!quote) {                                   /* {1..999999} would take forever */
      if (*s == '.' && s[1] == '.') range = 1;
      digits = *s >= '0' && *s <= '9' ? digits + 1 : 0;
      if (range && digits > 4) return 1;
    }
    if (*s == '$' && s[1]) {
      const char *n = s + 1, *e; char name[128]; int brace = *n == '{';
      if (*n == '(' || *n == '[') return 1;
      if (!quote && *n == '\'') { quote = 'C'; s++; continue; }
      if (brace) n++;
      if (strchr("0123456789@*#?-", *n) || (*n == '_' && !name_char(n[1]))) return 1;   /* $1, $?, $_ differ in here */
      for (e = n; name_char(*e); e++) ;
      if (brace && *e != '}') return 1;             /* ${x:=y} and friends can change things */
      if (e > n && e - n < 127) {
        const char *v;
        memcpy(name, n, e - n); name[e - n] = 0; v = get_string_value(name);
        if (!v && strict) return 3;                 /* "set -u" is on, so bash itself would stop here */
        if (!v || !*v) snprintf(blank, room, "$%s", name);
        s = brace ? e : e - 1;
      }
    }
  }
  return quote ? 2 : 0;
}

/* Would bash run a command while it reads this word, as with $(...), `...` or <(...)? When in doubt, yes. */
static int runs_code(const char *w) {
  int quote = 0; const char *s, *e;
  for (s = w; *s; s++) {
    if (quote == '\'') { if (*s == '\'') quote = 0; continue; }
    if (quote == 'C') { if (*s == '\\' && s[1]) s++; else if (*s == '\'') quote = 0; continue; }
    if (*s == '\\') { if (!*++s) break; continue; }
    if (*s == '"') { quote = quote ? 0 : '"'; continue; }
    if (!quote && *s == '\'') { quote = '\''; continue; }
    if (*s == '`' || (*s == '@' && s[1] == 'P' && s[2] == '}')) return 1;
    if (!quote && (*s == '<' || *s == '>') && s[1] == '(') return 1;
    if (!quote && *s == '$' && s[1] == '\'') { quote = 'C'; s++; continue; }
    if (*s == '$' && s[1] == '(') {
      int open = 1;
      if (s[2] != '(') return 1;
      for (e = s + 3; *e && open; e++) open += (*e == '(') - (*e == ')');   /* $((a b) c) is a command, and $((1 + 2)) a sum */
      if (*e && *e != ')') return 1;
      s += 2;
    }
  }
  return 0;
}

/* Could this name, far down a long list, change the answer? An option can, and so can a name that ends with a slash, . or ..,
   the top of the system and what is right below it, and the home folder. */
static int matters(const char *s) {
  const char *home = get_string_value("HOME"), *b; size_t n = strlen(s), h = home ? strlen(home) : 0;
  if (!n || *s == '-' || s[n - 1] == '/') return 1;
  while (h && home[h - 1] == '/') h--;
  if (h && n == h && !strncmp(s, home, h)) return 1;
  for (b = s + n; b > s && b[-1] != '/'; b--);
  return !strcmp(b, ".") || !strcmp(b, "..") || (*s == '/' && strspn(s, "/") == (size_t)(b - s));
}

/* Expands one word in the scope of the prompt, so that "rm $i" means your $i and not one of the engine's. With before, the number of
   names that came earlier, a list that gets too long is cut: the first 500 names and those that matter stay, and "names" is set. */
static int expand(const char *word, const char *before) {
  static long blanks; long i = 0, n; intmax_t more; int cut, verdict, depth = variable_context;
  void *scope = shell_variables, *reply, *empty; WORD_LIST *w, *l = NULL; char blank[140] = "";
  shell_variables = global_variables; variable_context = 0; setifs(find_variable("IFS"));
  if (!(verdict = vet(word, blank, sizeof blank))) l = expand_words(make_word_list(make_word(word), NULL));
  shell_variables = scope; variable_context = depth; setifs(find_variable("IFS"));
  if (verdict || !(reply = find_variable("reply"))) return verdict ? verdict : 1;
  if (*blank && (empty = find_variable("empty"))) bind_array_element(empty, blanks++, blank, 0);
  for (n = 0, w = l; w; w = w->next) n++;
  cut = before && n > 500 && legal_number(before, &more) && n + more > 1500;
  if (cut) bind_variable("names", "1", 0);           /* an array of 100,000 names would take longer than all the rest */
  for (n = 0; l; l = l->next, n++) if (!cut || n < 500 || matters(l->word->word)) bind_array_element(reply, i++, l->word->word, 0);
  return 0;
}

static int decline(const char *why) { printf("%sno preview: %s%s\n", find_variable("OWL_PLAIN") ? "" : "d\t", why, find_variable("OWL_PLAIN") ? "" : "\n="); fflush(stdout); return 0; }

/* history_tokenize makes two words of $((1+2)), the second one a bracket. Puts that back on the first, if it stands right behind it in the line. */
static int join(char **t, long i, const char *line, void *words, long at) {
  const char *s; int open = 0; char *whole;
  for (s = t[i - 1]; *s; s++) open += (*s == '(') - (*s == ')');
  if (open != 1 || !strstr(t[i - 1], "$((") || asprintf(&whole, "%s)", t[i - 1]) < 0) return 0;
  if (!strstr(line, whole)) { free(whole); return 0; }
  t[i - 1] = t[i] = whole; bind_array_element(words, at - 1, whole, 0);
  return 1;
}

/* Splits a line into words the way bash does, into the array. Returns 0 when it is more than one line. */
static int split(const char *line, void *words) {
  char **t = history_tokenize(line); const char *c; long i, at = 0, lines = 0;
  for (i = 0; t && t[i]; i++) if (strcmp(t[i], ")") || !i || !join(t, i, line, words, at)) bind_array_element(words, at++, t[i], 0);
  for (c = line + strspn(line, " \t\n"); *c; c++) if (*c == '\n' && c[strspn(c, " \t\n")]) lines++;
  for (i = 0; t && t[i]; i++) for (c = t[i]; *c; c++) if (*c == '\n') lines--;
  return lines <= 0;                                /* history_tokenize drops the line breaks between words */
}

/* For code that another shell runs: forgets the variables of this one that are not exported, or all of them. Only in a copy. */
static int forget(int all) {
  static const char *const keep[] = { "BASH", "OWL_", "EUID", "UID", "PPID", "PWD", "PATH", "IFS", "SHELLOPTS", NULL };
  int depth = variable_context, i, j; void *scope = shell_variables; char ***v, ***x;
  shell_variables = global_variables; variable_context = 0; strict = 0;
  v = all_shell_variables(); x = all ? NULL : all_exported_variables();
  for (i = 0; v && v[i]; i++) {
    for (j = 0; keep[j] && strncmp(*v[i], keep[j], strlen(keep[j])); j++) ;
    if (keep[j]) continue;
    for (j = 0; x && x[j] && strcmp(*v[i], *x[j]); j++) ;
    if (!x || !x[j]) unbind_variable(*v[i]);
  }
  bind_variable("IFS", " \t\n", 0);
  shell_variables = scope; variable_context = depth; setifs(find_variable("IFS"));
  return 0;
}

static unsigned long number(const char **s) { unsigned long n = 0; for (; **s >= '0' && **s <= '9'; ++*s) n = n * 10 + **s - '0'; return n; }   /* no strtoul, for the same reason as no sscanf */

static int member(const char *groups, gid_t g) {
  for (; *groups; groups += strspn(groups, " ")) { if (strspn(groups, "0123456789") == 0) break; if (number(&groups) == g) return 1; }
  return 0;
}

/* May a user with these groups do all of this with a file: r, w, x, or o for owning it? For a command that runs as somebody else, as
 * with sudo -u. It goes along the path like Linux does, because a folder on the way may be closed. 0 yes, 1 no, 2 nobody can tell. */
static int may(const char *want, uid_t uid, const char *groups, const char *path) {
  char cur[PATH_MAX] = "", rest[PATH_MAX], next[PATH_MAX], to[PATH_MAX]; const char *need; struct stat st; struct statvfs fs; int links = 0, bits, last;
  size_t n; ssize_t len;
  if (!*path || strlen(path) >= PATH_MAX) return 2;
  strcpy(rest, path);
  for (;;) {
    if (*rest == '/') { strcpy(cur, "/"); memmove(rest, rest + strspn(rest, "/"), strlen(rest + strspn(rest, "/")) + 1); }
    last = !*rest; need = last ? want : "x";
    if (stat(*cur ? cur : ".", &st)) return errno == ENOENT || errno == ENOTDIR ? 1 : 2;
    if (strchr(need, 'o') && st.st_uid != uid) return 1;
    bits = (strchr(need, 'r') ? 4 : 0) | (strchr(need, 'w') ? 2 : 0) | (strchr(need, 'x') ? 1 : 0);
    if (uid && bits) {
      if (st.st_uid == uid) { if (bits & ~(st.st_mode >> 6)) return 1; }
      else if (getxattr(*cur ? cur : ".", "system.posix_acl_access", NULL, 0) > 0) return 2;    /* more rules than the usual nine letters */
      else if (bits & ~(st.st_mode >> (member(groups, st.st_gid) ? 3 : 0))) return 1;
    }
    if (last) return bits & 2 && !statvfs(*cur ? cur : ".", &fs) && fs.f_flag & ST_RDONLY;
    n = strcspn(rest, "/");
    len = snprintf(next, sizeof next, "%s%s%.*s", cur, *cur && cur[strlen(cur) - 1] != '/' ? "/" : "", (int)n, rest);
    if (len < 0 || (size_t)len >= sizeof next) return 2;
    memmove(rest, rest + n + strspn(rest + n, "/"), strlen(rest + n + strspn(rest + n, "/")) + 1);
    if (lstat(next, &st)) return errno == ENOENT || errno == ENOTDIR ? 1 : 2;
    if (!S_ISLNK(st.st_mode)) { strcpy(cur, next); continue; }
    if (++links > 40 || (len = readlink(next, to, sizeof to - 1)) <= 0 || len + strlen(rest) + 2 > sizeof to) return 2;
    to[len] = 0; if (*rest) { strcat(to, "/"); strcat(to, rest); }
    strcpy(rest, to);                               /* goes on from the folder the link is in, or from / */
  }
}

static int may_as(const char *want, const char *uid, const char *groups, const char *path) { return may(want, number(&uid), groups, path); }

/* May root in a container change the permissions of this file? Linux allows O_NOATIME to exactly those who may. Opening a file or folder to
   read changes nothing, and the rest is never opened. 0 yes, 1 no, 2 can't tell. */
static int holds(const char *path) {
  struct stat st; int fd;
  if (stat(path, &st) || (!S_ISREG(st.st_mode) && !S_ISDIR(st.st_mode))) return 2;
  if ((fd = open(path, O_RDONLY | O_NOATIME | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)) < 0) return errno == EPERM ? 1 : 2;
  close(fd);
  return 0;
}

/* Runs in the copy. The copy must never run the user's traps, or trip over options such as "set -e". */
static int run_engine(const char *line) {
  static const char off[] = "euxv"; long i;
  function_trace_mode = error_trace_mode = 0;       /* so that the next line drops every trap */
  restore_original_signals(); without_job_control(); subshell_environment = 0x8;
  strict = unbound_vars_is_error; expand_aliases = 0;   /* aliases in the line are already resolved; ours must not change */
  for (i = 0; off[i]; i++) change_flag(off[i], '+');
  if (!split(line, make_new_array_variable(copy("OWL_TOK")))) return decline("more than one line is not covered yet");
  if (place_keywords_in_env) return decline("set -k is on");   /* it takes x=y away from the command, wherever it stands */
  if (!engine) return decline("bashowl has not been switched on here");
  if (outdated()) return decline("bashowl was updated or removed, so open a new terminal");
  bind_variable("OWL_HOME", home, 0); bind_variable("OWL_COMMANDS", commands, 0);
  parse_and_execute(copy(engine), "bashowl", EVAL_FLAGS);
  i = parse_and_execute(copy("_owl_main"), "bashowl", EVAL_FLAGS);
  fflush(stdout);
  return i != 0;
}

static void stop(void) {
  if (job >= 0) close(job);
  if (worker > 0) kill(-worker, SIGTERM);
  job = -1; worker = 0;
}

static void start(const char *line) {
  int p[2], null;
  if (pipe(p)) return;
  fflush(stdout); fflush(rl_outstream);
  if ((worker = fork()) < 0) { close(p[0]); close(p[1]); worker = 0; return; }
  if (worker == 0) {
    setpgid(0, 0);
    signal(SIGTERM, SIG_DFL); signal(SIGINT, SIG_DFL); signal(SIGALRM, SIG_DFL);
    alarm(5);                                                   /* give up on anything slower than this */
    null = open("/dev/null", O_RDWR);
    dup2(null, 0); dup2(p[1], 1); dup2(null, 2);
    if (p[0] > 2) close(p[0]);
    if (p[1] > 2) close(p[1]);
    if (null > 2) close(null);
    if (*line && !strchr(" \t", line[strlen(line) - 1])) bind_variable("OWL_OPEN", "1", 0);   /* the last word may still grow */
    run_engine(line);
    _exit(0);
  }
  setpgid(worker, worker);
  close(p[1]);
  job = p[0]; have = 0;
  fcntl(job, F_SETFD, FD_CLOEXEC); fcntl(job, F_SETFL, O_NONBLOCK);
}

/* Reads what the worker has sent. Returns 1 once the preview is complete. */
static int collect(void) {
  ssize_t n = 0; char *s, *e; int finished = 0;
  while (have < sizeof inbox - 1 && (n = read(job, inbox + have, sizeof inbox - 1 - have)) > 0) have += n;
  if (n < 0 && (errno == EAGAIN || errno == EINTR)) return 0;
  close(job); job = -1; worker = 0; inbox[have] = 0; nrows = stale = 0;
  for (s = inbox; *s; s = e) {
    e = s + strcspn(s, "\n"); if (*e) *e++ = 0;
    if (*s == '=') finished = 1;                                /* the engine always ends with this */
    else if (s[0] && s[1] == '\t' && nrows < ROWS) { tint[nrows] = s[0]; snprintf(row[nrows++], ROW_BYTES, "%s", s + 2); }
  }
  if (!finished) { nrows = 1; tint[0] = 'd'; strcpy(row[0], "no preview: it took too long, or something went wrong"); }
  return 1;
}

/* ---- Drawing ---- */

/* Prints text cut to the width of the window. File names can contain anything, so control characters
 * are replaced: a file name must never be able to send commands to the terminal. */
static void put(const char *s, int room) {
  mbstate_t st; wchar_t w; size_t n, left = strlen(s); int used = 0, width, total = 0;
  const char *p = s;
  memset(&st, 0, sizeof st);
  for (n = left; n; ) { size_t k = mbrtowc(&w, p, n, &st); if (k == 0 || k > n) { memset(&st, 0, sizeof st); k = 1; w = L'?'; } width = wcwidth(w); total += width < 0 ? 1 : width; p += k; n -= k; }
  memset(&st, 0, sizeof st);
  if (total > room) room -= 3;
  while (left) {
    size_t k = mbrtowc(&w, s, left, &st); int bad = 0;
    if (k == 0 || k > left) { memset(&st, 0, sizeof st); k = 1; bad = 1; }
    width = bad ? 1 : wcwidth(w);
    if (!bad && (width < 0 || iswcntrl(w))) { bad = 1; width = 1; }
    if (used + width > room) { fputs("...", rl_outstream); break; }
    if (bad) fputc('?', rl_outstream); else fwrite(s, 1, k, rl_outstream);
    used += width; s += k; left -= k;
  }
}

static const char *colour(char c) {
  if (stale) return "\033[90m";
  switch (c) { case 'r': return "\033[91m"; case 'g': return "\033[92m"; case 'y': return "\033[93m"; case 'd': return "\033[90m"; default: return ""; }
}

/* Draws the rows below the line being typed and puts the cursor back where it was. */
static void draw(void) {
  int lines = 24, cols = 80, below = _rl_vis_botlin - _rl_last_v_pos, n = nrows, i;
  FILE *o = rl_outstream;
  rl_get_screen_size(&lines, &cols);
  if (below < 0) below = 0;
  if (n > lines - _rl_vis_botlin - 2) n = lines - _rl_vis_botlin - 2;
  if (n < 0) n = 0;
  if (!n && !drawn) return;
  for (i = 0; i < below + n; i++) fputs("\033D", o);            /* make room, scrolling if we are at the bottom */
  if (below + n) fprintf(o, "\033[%dA", below + n);
  fputs("\0337", o);
  if (below) fprintf(o, "\033[%dB", below);
  for (i = 0; i < n; i++) { fputs("\033[B\r\033[K  ", o); fputs(colour(tint[i]), o); put(row[i], cols - 4); fputs("\033[m", o); }
  fputs(n ? "\033[J\0338" : "\033[B\r\033[J\0338", o);
  fflush(o);
  drawn = n;
}

static void wipe(void) { int keep = nrows; nrows = 0; draw(); nrows = keep; }

/* ---- The hooks ---- */

/* ble.sh draws the line itself, and readline never sees what is typed. Then we have nothing to show, and stay away from the screen. */
static int ble(void) { const char *v = get_string_value("_ble_attached"); return v && *v; }

/* True at the ordinary prompt. False inside "read -e" and on the second line of an unfinished command. */
static int at_prompt(void) { return enabled && rl_attempted_completion_function && current_prompt_string == ps1_prompt && !ble(); }

/* Compares the line with the last one we looked at, starts a new preview if it changed, and draws what we have. */
static void look(void) {
  if (!at_prompt()) return;
  if (rl_readline_state & SEARCHING) { stop(); free(last); last = NULL; nrows = 0; draw(); return; }
  if (!last || strcmp(last, rl_line_buffer)) {
    int waiting = 0; char *line;
    free(last); last = strdup(rl_line_buffer);
    stop();
    line = resolve(last);
    if (!worth_a_look(line)) nrows = 0;
    else {
      stale = 1;
      if (ioctl(fileno(rl_instream), FIONREAD, &waiting) == 0 && waiting > 0) { free(last); last = NULL; } /* more keys are coming */
      else start(line);
    }
    free(line);
  }
  draw();
}

static void on_redisplay(void) {
  int rows = _rl_vis_botlin, point = rl_point;
  rl_redisplay();
  if (drawn && _rl_vis_botlin > rows) {              /* a long line has wrapped onto our rows, which readline knows nothing about */
    rl_point = rl_end; rl_redisplay();
    fputs("\033[J", rl_outstream); drawn = 0;        /* clear everything after the end of the line */
    rl_point = point; rl_redisplay();
  }
  look();
}

static void on_finish(void) { rl_redisplay_function = rl_redisplay; rl_deprep_terminal(); }   /* the line is done */

static int on_wait(FILE *in) {
  int c, n, sig, fd = fileno(in), inside = rl_readline_state & MORE_INPUT; sigset_t hold, before; fd_set r;
  if (at_prompt() && rl_redisplay_function != on_redisplay) { rl_redisplay_function = on_redisplay; look(); }
  sigemptyset(&hold); sigaddset(&hold, SIGINT); sigaddset(&hold, SIGWINCH);
  while (at_prompt()) {
    FD_ZERO(&r); FD_SET(fd, &r); if (job >= 0) FD_SET(job, &r);
    sigprocmask(SIG_BLOCK, &hold, &before);                     /* so that no signal slips in between the next two steps */
    errno = EINTR;
    n = rl_pending_signal() ? -1 : pselect((job > fd ? job : fd) + 1, &r, NULL, NULL, NULL, &before);
    if (n < 0 && errno != EINTR) n = -2;
    sigprocmask(SIG_SETMASK, &before, NULL);
    if (n == -2) break;
    if (n < 0) {
      if ((sig = rl_pending_signal())) {
        wipe();
        if (sig == SIGINT) { stop(); nrows = 0; }
        if (sig == SIGWINCH) rl_redisplay_function = rl_redisplay;   /* or readline prints the whole line a second time */
        rl_check_signals();
        if (sig != SIGINT) rl_redisplay_function = on_redisplay;
        if (sig == SIGWINCH) draw();
      }
      if (rl_signal_event_hook) (*rl_signal_event_hook)();      /* for Ctrl-C this jumps straight to a new prompt */
      continue;
    }
    if (job >= 0 && FD_ISSET(job, &r) && collect()) draw();
    if (FD_ISSET(fd, &r)) break;
  }
  c = rl_getc(in);
  /* Enter, Tab and friends print below the line. So may a key such as Alt-C, when a command is bound to it. */
  if (drawn && c >= 0 && (inside || (c < 32 && c != 27 && c != 8))) wipe();
  return c;
}

/* ---- The "bashowl" command ---- */

static void off(void) {
  if (!enabled) return;
  stop(); enabled = nrows = drawn = 0;
  rl_redisplay_function = rl_redisplay; rl_getc_function = rl_getc; rl_deprep_term_function = rl_deprep_terminal;
}

#define USAGE "bashowl on | off | status | explain 'command' | help"

/* Shown by "bashowl help" and by bash's own "help bashowl". tests/help.py checks that nothing is missing here or in bashowl.1. */
static char *const help[] = {
  "Shows what a command will do while you type it, before you press Enter.",
  "It only reads. It never runs the command you are typing.",
  "",
  "  bashowl on                 show previews in this terminal again",
  "  bashowl off                show no previews in this terminal",
  "  bashowl status             say whether it is on",
  "  bashowl explain 'command'  print the preview of one command, without running it",
  "  bashowl help               show this text",
  "",
  "A setting you can put in ~/.bashrc:",
  "",
  "  BASHOWL_LIMIT=5000         stop counting after this many files, and say \"at least\"",
  "",
  "More: https://github.com/bashowl/bashowl, or \"man bashowl\" if you installed the package.",
  NULL
};

static void show_help(void) {
  const char *s = commands; size_t n, used = 80; int i;
  for (i = 0; help[i]; i++) puts(help[i]);
  if (!s) return;
  fputs("\nIt has previews for > and >>, and for these commands:\n", stdout);
  for (; *(s += strspn(s, "/")); s += n, used += n + 1) {
    n = strcspn(s, "/");
    if (used + n > 76) { fputs("\n ", stdout); used = 1; }
    printf(" %.*s", (int)n, s);
  }
  puts("");
}

static int say(WORD_LIST *args) {
  const char *verb = args ? args->word->word : "status";
  if (!strcmp(verb, "on") && args->next && !read_engine(args->next->word->word)) {
    fprintf(stderr, "bashowl stays off: %s, commands.txt or the folder rules next to it is missing or damaged\n", args->next->word->word); return 1;
  }
  if (!strcmp(verb, "on")) { rl_getc_function = on_wait; rl_deprep_term_function = on_finish; enabled = 1; return 0; }
  if (!strcmp(verb, "off")) { off(); return 0; }
  if (!strcmp(verb, "status")) { printf("bashowl is %s\n", !enabled ? "off" : ble() ? "on, but can't show anything while ble.sh draws the line" : "on"); return 0; }
  if (!strcmp(verb, "expand") && args->next) return expand(args->next->word->word, args->next->next ? args->next->next->word->word : NULL);   /* used by the engine */
  if (!strcmp(verb, "kind") && args->next) return kind_of(args->next->word->word, strlen(args->next->word->word));   /* and the next five */
  if (!strcmp(verb, "split") && args->next) { void *reply = find_variable("reply"); return !reply || !split(args->next->word->word, reply); }
  if (!strcmp(verb, "forget")) return find_variable("OWL_TOK") ? forget(!!args->next) : 2;
  if (!strcmp(verb, "may") && args->next && args->next->next && args->next->next->next && args->next->next->next->next)
    return may_as(args->next->word->word, args->next->next->word->word, args->next->next->next->word->word, args->next->next->next->next->word->word);
  if (!strcmp(verb, "holds") && args->next) return holds(args->next->word->word);
  if (!strcmp(verb, "runs")) {
    void *reply = find_variable("reply");
    for (args = args->next; args && reply; args = args->next) if (runs_code(args->word->word)) { bind_array_element(reply, 0, args->word->word, 0); return 0; }
    return 1;
  }
  if (!strcmp(verb, "explain") && args->next && !args->next->next) {    /* without quotes only the first word would be looked at */
    char *line = resolve(args->next->word->word); pid_t kid; int st = 1; sigset_t child, before;
    sigemptyset(&child); sigaddset(&child, SIGCHLD);
    fflush(stdout);
    sigprocmask(SIG_BLOCK, &child, &before);              /* or bash's own handler may collect the copy before we do */
    if ((kid = fork()) == 0) {
      int null = open("/dev/null", O_RDWR); dup2(null, 0); dup2(null, 2);
      sigprocmask(SIG_SETMASK, &before, NULL);
      bind_variable("OWL_PLAIN", "1", 0); _exit(run_engine(line));
    }
    free(line);
    if (kid > 0) while (waitpid(kid, &st, 0) < 0 && errno == EINTR) ;
    sigprocmask(SIG_SETMASK, &before, NULL);
    if (st) puts("no preview: something went wrong");
    return st != 0;
  }
  if (!strcmp(verb, "help") || !strcmp(verb, "--help") || !strcmp(verb, "-h")) { show_help(); return 0; }
  fputs("usage: " USAGE "\n", stderr);
  return 2;
}

int bashowl_builtin_load(char *name) { (void)name; return 1; }
void bashowl_builtin_unload(char *name) { (void)name; off(); }

struct builtin bashowl_struct = { "bashowl", say, 1, help, USAGE, 0 };
END_OF_THIS_PART
}
file_engine() { cat <<'END_OF_THIS_PART'
# engine.bash - works out what a command line would do, without running it.
#
# This runs in a throwaway copy of your shell. The plugin has already split the line into OWL_TOK, and
# "bashowl expand WORD" fills the array reply with what bash would turn that word into.
# The rule that matters most: when unsure, say "no preview". A wrong preview is worse than none.

# The plugin also says where this file is, in OWL_HOME, and which commands have a rule, in OWL_COMMANDS: /cp/mv/rm/
# "bashowl kind NAME" ends with the kind of a command, as in commands.txt, or with 0. OWL_OPEN is set while the last word may still grow.
[[ $BASHOWL_LIMIT =~ ^[1-9][0-9]{0,8}$ ]] || BASHOWL_LIMIT=5000      # stop counting after this many files

# ---- 1. Reading words -----------------------------------------------------------------------------

# Expands one word into reply. Sets why and fails when that is not possible. With a second word, the number of names before this one,
# a list that gets too long is cut, and names is set.
_owl_expand() {
  reply=(); bashowl expand "$@"
  case $? in
    0) if [[ $inner && $1 == *[*?[]* ]] && (( base_me != EUID )); then _owl_unseen "$1" || return; fi; return 0 ;;
    2) why=quiet ;;                                    # a quote is still open: wait for more
    3) why="${1:0:30} is not set, so bash will stop (set -u is on)" ;;
    *) why="${1:0:30} is only known once it runs" ;;
  esac
  return 1
}

# Fills args and flags from the words of a command.
_owl_words() {
  local w r only=; args=() flags=()
  for w in "$@"; do
    _owl_expand "$w" || return
    for r in "${reply[@]}"; do
      if [[ $only ]]; then args+=("$r")
      elif [[ $r == -- ]]; then only=1
      elif [[ $r == -?* ]]; then flags+=("$r")
      else args+=("$r"); fi
    done
  done
}

# _owl_has x long : was the option -x, or --long, given?
_owl_has() {
  local f
  for f in "${flags[@]}"; do
    if [[ $f == --* ]]; then [[ -n $2 && ( $f == --$2 || $f == --$2=* ) ]] && return 0
    elif [[ -n $1 && $f == -*$1* ]]; then return 0; fi
  done
  return 1
}

# _owl_only letters long-options unsupported : gives up when there is an option we do not model.
_owl_only() {
  local f t
  for f in "${flags[@]}"; do
    if [[ $f == --* ]]; then [[ "|$2|" == *"|${f%%=*}|"* ]] || { why="${f%%=*} is not covered yet"; return 1; }
    else
      t=${f#-}; [[ $1 ]] && t=${t//[$1]/}; [[ -z $t ]] && continue
      if [[ $3 && $t == *[$3]* ]]; then why="$f is not covered yet"; else _owl_fails "$cmd stops with an error: it reads $f as an option"; fi
      return 1
    fi
  done
}

# _owl_options SHORT LONG words... : reads options the way getopt does, for commands where an option takes a word with it. The words are
# already expanded. SHORT is as in getopt, "cm:v", and with a + in front, options end at the first name. LONG names the letter each long option stands for, "mode/m: verbose/v context/Z::".
# opts gets the letters in the order they were given, val[x] the word that came with x, and args the rest.
_owl_options() {
  local s=$1 l=$2 w f k h only= need=; shift 2; args=() opts= val=()
  for w in "$@"; do
    if [[ $need ]]; then val[$need]=$w need=
    elif [[ $only || $w != -?* ]]; then args+=("$w"); [[ $s == +* ]] && only=1
    elif [[ $w == -- ]]; then only=1
    elif [[ $w == --* ]]; then
      f=${w%%=*} k= h=; for h in $l help/- version/-; do                 # a long option may be cut short, as long as only one fits
        [[ --$h == "$f"/* ]] && { k=${h##*/}; break; }
        [[ --$h == "$f"* ]] && { [[ $k && $k != "${h##*/}" ]] && { k='!'; break; }; k=${h##*/}; }
      done
      case $k in
        '' | '!') _owl_fails "$cmd stops with an error: it reads $w as an option"; return 1 ;;
        -) last=ok; return 1 ;;                                          # --help and --version only print
        ?::) val[${k:0:1}]= ; [[ $w == *=* ]] && val[${k:0:1}]=${w#*=} ;;
        ?:) if [[ $w == *=* ]]; then val[${k:0:1}]=${w#*=}; else need=${k:0:1}; fi ;;
        *) [[ $w == *=* ]] && { _owl_fails "$cmd stops with an error: ${w%%=*} takes no value"; return 1; } ;;
      esac
      opts+=${k:0:1}
    else
      for (( f = 1; f < ${#w}; f++ )); do
        k=${w:f:1}
        if [[ $s != *"$k"* || $k == : ]]; then _owl_fails "$cmd stops with an error: it reads $w as an option"; return 1; fi
        opts+=$k; [[ $s == *"$k:"* ]] || continue
        if [[ ${w:f+1} ]]; then val[$k]=${w:f+1}; else need=$k; fi; break
      done
    fi
  done
  [[ $need && $s == +* ]] && { hungry=1; return 1; }
  [[ ! $need ]] || { _owl_fails "$cmd stops with an error: -$need needs a word after it"; return 1; }
}
_owl_twice() { # letter : for an option whose every word is checked, while only the last one counts
  [[ ${opts//[!$1]/} == ??* ]] && why="the same option twice is not covered yet"
}
# Expands all words into reply. Of a wildcard that fits more names than we count it keeps only the first, unless one could be an option.
_owl_all() {
  local w all=() IFS=/
  for w in "$@"; do
    _owl_expand "$w" || return
    if (( ${#reply[@]} > BASHOWL_LIMIT )) && [[ "/${reply[*]}" != */-* ]]; then reply=("${reply[@]:0:BASHOWL_LIMIT+1}"); fi
    all+=("${reply[@]}")
  done
  reply=("${all[@]}")
}

_owl_enough() { # looks at no more names than we count
  (( ${#args[@]} > BASHOWL_LIMIT )) && { args=("${args[@]:0:BASHOWL_LIMIT}"); more=1 last=maybe; }
}
# Reads options the way getopt_long does, for commands that take values. Each word of the first argument is LETTERS/LONG:
# "f/force S:/suffix: u/update:: i/ /debug i::/in-place::". One : means that a value must follow, two that it can, after = or right behind the letter.
# flags gets the long name, as in --suffix=.bak, or the letter where there is no long one. args gets everything else.
_owl_getopt() {
  local spec=$1 o w l v r=() i hit only= exact; shift; args=() flags=()
  for w in "$@"; do
    _owl_expand "$w" ${#r[@]} || return
    # more than 1500 names, one by one, would take longer than a person waits, so bashowl expand has cut the list and set names.
    # rm takes its names in order, so the first 500 are right whatever follows. Of the rest, only options and the folders that matter most count
    [[ $names && $cmd != rm ]] && { why="more than 1500 names are too many to check one by one"; return 1; }
    r+=("${reply[@]}")
  done
  for (( i = 0; i < ${#r[@]}; i++ )); do
    w=${r[i]}
    if [[ $only || $w != -?* ]]; then args+=("$w"); continue; elif [[ $w == -- ]]; then only=1; continue; fi
    if [[ $w == --* ]]; then
      w=${w#--} v=; [[ $w == *=* ]] && v="=${w#*=}"; w=${w%%=*} hit=() exact=
      [[ $w ]] && for o in $spec help version; do
        o=${o#*/}; l=${o%%:*}; [[ $o && $l == "$w" ]] && hit=("$o") && break; [[ $o && $l == "$w"* ]] && hit+=("$o")
      done
      if (( ${#hit[@]} > 1 )); then why="--$w could be short for several options"; return 1; fi
      o=${hit[0]}; l=${o%%:*}
      if [[ ! $o || ( $v && $o != *: ) ]]; then _owl_fails "$cmd stops with an error: it does not know --$w${v:+ with a value}"; return 1; fi
      [[ $l == @(help|version) ]] && { args=() flags=(); return 1; }       # it prints that and stops
      if [[ $o == *[!:]: && ! $v ]]; then (( ++i < ${#r[@]} )) || { _owl_fails "--$l needs a word after it"; return 1; }; v="=${r[i]}"; fi
      flags+=("--$l$v")
    else
      w=${w#-}; while [[ $w ]]; do
        v=${w:0:1} w=${w:1} l=; for o in $spec; do [[ ${o%%/*} == *"$v"* && $v != [:/] ]] && { l=$o; break; }; done
        [[ $l ]] || { _owl_fails "$cmd stops with an error: it does not know -$v"; return 1; }
        o=-$v; [[ ${l#*/} ]] && { o=${l#*/}; o=--${o%%:*}; }
        if [[ ${l%%/*} == *:: ]]; then o+="=$w" w=
        elif [[ ${l%%/*} == *: ]]; then
          [[ $w ]] || { (( ++i < ${#r[@]} )) || { _owl_fails "-$v needs a word after it"; return 1; }; w=${r[i]}; }
          o+="=$w" w=
        fi
        flags+=("$o")
      done
    fi
  done
}
_owl_pick() { # option value choices... : which choice does the value mean? It may be shortened. Choices that mean the same are written a|b
  local o=$1 v=$2 c w hit=(); shift 2; reply=()
  for c in "$@"; do
    for w in ${c//|/ }; do [[ $w == "$v" ]] && { reply=("${c%%|*}"); return; }; done
    for w in ${c//|/ }; do [[ $w == "$v"* ]] && { hit+=("${c%%|*}"); break; }; done
  done
  (( ${#hit[@]} == 1 )) && { reply=("${hit[0]}"); return; }
  _owl_fails "$cmd stops with an error: $o cannot be '$v'"; return 1
}
_owl_offers() { # option words : does the command installed here know this option? Its help text has the words then
  [[ $help ]] || help=$(LC_ALL=C command "$cmd" --help 2>/dev/null)
  [[ $help == *"GNU coreutils"* ]] || { why="bashowl does not know this version of $cmd"; return 1; }
  [[ $help == *"$2"* ]] || { _owl_fails "$cmd here is too old for $1"; return 1; }
}
_owl_environment() { # name : what the command finds under this name in its environment, into reply
  reply=()
  [[ $given == *" $1 "* ]] && { why="$1 is set just for this command"; return 1; }
  [[ -v $1 && ${!1@a} == *x* ]] || return 0
  [[ $scrub ]] && { why="$scrub may not pass $1 on"; return 1; }
  reply=("${!1}")
}

_owl_fails() { note+=("$1"); last=fail; }                              # the command would end with an error
_owl_blind() { # sentence : this part of the line has no preview, but the others may have one
  local b; for b in "${blind[@]}"; do [[ $b == "$1" ]] && return; done; blind+=("$1")
}
_owl_hidden() { # a name that seems not to be there: or may you only not look? Then nobody knows
  local d=$1; while [[ ! -e $d && $d == */* ]]; do d=${d%/*}; [[ -d ${d:-/} ]] && ! { [[ -x ${d:-/} ]] && _owl_may x "${d:-/}"; } && { why="you may not look inside ${d:-/}"; return; }; done
  return 1
}
_owl_missing() { # a name that is not there: is it a pattern that matched nothing?
  _owl_hidden "$1" && return
  if [[ ! $1 ]]; then _owl_fails "an empty name does not exist"; elif [[ $1 == *[*?[]* ]]; then _owl_fails "nothing matches $1"; else _owl_fails "$1 does not exist"; fi
}
_owl_opens() { # names... : files that a command opens for writing before it does anything else. Fails at the first one it cannot open
  local f d w l=() keys=() bad=
  for f in "$@"; do
    [[ $f == /dev/std@(out|err) ]] && continue; w=$f
    if [[ -L $f ]]; then [[ -e $f ]] || { why="$f is a broken link"; return 1; }; f=$(realpath -- "$f"); f=${f#"$PWD"/}; fi
    d=.; [[ $f == */* ]] && d=${f%/*} && d=${d:-/}
    if [[ ! $f ]]; then bad="a file to write to has no name"
    elif [[ ! -d $d ]]; then _owl_hidden "$d" && return 1; bad="there is no folder $d"
    elif [[ -d $f ]]; then bad="$f is a folder"
    elif [[ -c $f || -b $f || -p $f ]]; then continue
    elif [[ ! -x $d ]] && _owl_may x "$d"; then why="you may not look inside $d"; return 1
    elif ! if [[ -e $f ]]; then _owl_may w "$w"; else _owl_may wx "$d"; fi; then bad="you may not write to $f"; fi
    [[ $bad ]] && break; l+=("$f")
  done
  _owl_once "${l[@]}" || return
  for f in "${reply[@]}"; do if [[ -e $f ]]; then over+=("$f"); else make+=("$f"); fi; done
  [[ ! $bad ]] || { _owl_fails "$bad, so $cmd stops"; return 1; }
}
_owl_listed() { [[ -r $1 ]] || { why="you may not look inside $1"; return 1; }; }     # folder : can you see which names are in it? What sudo sees doesn't help
_owl_empty() { # folder
  _owl_listed "$1" || return
  [[ -z $(find "${1/#-/./-}" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null) ]]
}

# Lists everything under the given paths into found, stopping at the limit. With flat set, only the paths themselves.
# walk=-L goes through links, and stay_on=-xdev doesn't go into other disks.
_owl_under() {
  local a=() t s p; found=()
  for p in "$@"; do [[ $p == -* ]] && p=./$p; a+=("$p"); done
  (( ${#a[@]} )) || return 0
  while IFS=$'\t' read -r -d '' t s p; do
    [[ $p ]] || { more=1; continue; }                                 # find could not read everything
    (( ${#found[@]} >= BASHOWL_LIMIT )) && { more=1; break; }
    found+=("$p"); kind[$p]=$t; size[$p]=$s
  done < <(find $walk "${a[@]}" $stay_on ${flat:+-maxdepth 0} -printf '%y\t%s\t%p\0' 2>/dev/null || printf 'x\t0\t\0')
}

# The same names without repeats, into reply. a.log, ./a.log, src/../a.log and link-to-this-folder/a.log are one file.
# keys gets the full path of every name given, in the same order.
_owl_once() {
  local p q i=0 r=() d=(); local -A real=() seen=(); keys=(); reply=()
  for p in "$@"; do _owl_split "$p"; real[$q]=1; done
  d=("${!real[@]}"); (( ${#d[@]} )) && readarray -d '' -t r < <(realpath -mz -- "${d[@]}" 2>/dev/null)
  (( ${#r[@]} == ${#d[@]} )) || { why="these names could not be looked up"; return 1; }
  for p in "${d[@]}"; do real[$p]=${r[i++]%/}; done
  for p in "$@"; do _owl_split "$p"; q=${real[$q]}${p:+/$p}; keys+=("$q"); [[ ${seen[/$q]} ]] || reply+=("$1"); seen[/$q]=1; shift; done
}
# The full path behind every name, with all links followed, into real.
_owl_real() {
  local p; real=(); (( $# )) || return 0
  readarray -d '' -t real < <(realpath -mz -- "$@" 2>/dev/null)
  if (( ${#real[@]} != $# )); then                                         # realpath refuses an empty name
    real=(); for p in "$@"; do real+=("${p:-/}"); done; readarray -d '' -t real < <(realpath -mz -- "${real[@]}" 2>/dev/null)
  fi
  (( ${#real[@]} == $# )) || { why="these names could not be looked up"; return 1; }
}
_owl_plain() { # name key : is the name written without going through a link or ..? here is the current folder
  local l=$1 s=$here; while [[ $l == ../* ]]; do l=${l#../} s=${s%/*}; done; l=${l#./}; l=${l%"${l##*[!/]}"}; [[ $l == /* ]] || l=$s/$l
  [[ $l == "$2" ]]
}
_owl_split() { # path : its folder into q, its last part into p
  p=${1%"${1##*[!/]}"}; case ${p##*/} in '' | . | ..) q=$1 p=; return ;; esac
  if [[ $p == */* ]]; then q=${p%/*}/ p=${p##*/}; else q=./; fi
}

# ---- Who runs it ----
# me is the user id a command runs as: yours, 0 behind sudo, or another one behind sudo -u NAME. Then as has the groups of that user, and login
# the name. root is set behind sudo and the like when they make the command root's.

_owl_may() { # rights path : may whoever runs this command do that? Rights are r, w and x. Ask this, and not [[ -w $file ]], which is only about you
  if [[ $as ]]; then
    bashowl may "$1" "$me" "$as" "$2"; case $? in 0) return 0 ;; 1) theirs_not=1 ;; *) why="bashowl can't see what $login may do with $2" ;; esac; return 1
  fi
  (( me || EUID == 0 )) || return 0
  [[ ( $1 != *r* || -r $2 ) && ( $1 != *w* || -w $2 ) && ( $1 != *x* || -x $2 ) ]]
}
_owl_read() { _owl_may r "$1" || return 1; [[ -r $1 ]] || return 2; }      # file : may they read it? 0 yes, 1 no, 2 yes, but you may not, so bashowl can't look
_owl_owns() { # path : does it belong to whoever runs this command?
  if [[ $as ]]; then bashowl may o "$me" "$as" "$1"; elif (( ! me )) && [[ $confined == ids ]]; then _owl_holds "$1" "$(stat -L -c %u -- "$1")"; else [[ -O $1 ]]; fi
}
_owl_groups() { groups=" ${as:-$(command id -G)} "; }                     # the groups of whoever runs this command, the main one first for others
_owl_umask() { # fills mask with the umask the command gets
  mask=$(( 8#$(umask) )); [[ $masked ]] || return 0
  case $masked in
    22) mask=$(( mask | 022 )) ;;                                        # sudo adds 022 to yours
    022) mask=$(( 022 )) ;;                                              # run0 starts from nothing
    *) [[ $masked == mine ]] && (( mask == 022 )) || { why="bashowl can't know the umask $cmd gets there"; return 1; } ;;     # some systems keep yours, others set 022
  esac
}

_owl_umask_for() { # the same, after _owl_mode. Only a mode such as +x, without u, g, o or a, depends on it
  local i; mask=$(( 8#$(umask) )); for (( i = 1; i < ${#mc[@]}; i += 5 )); do (( mc[i] )) || { _owl_umask; return; }; done
}

# ---- 2. What each command would do ------------------------------------------------------------------
# That is in rules/NAME.bash, one file for each command, and it is read only when that command is in the line.
# Its function _owl_NAME fills: del, over, make, chg, moved, back (paths) and warn, note (sentences). back has pairs, like moved: a file, and
# the name its old version is kept under. swap[path]=1 says that a new file takes the place of this one. grave has the warnings
# that stand above "no preview" too, and top the system folders for one of them: an ordinary user would miss them there.

_owl_knows() { [[ $OWL_COMMANDS == *"/$1/"* ]]; }                      # a / can't be part of a name, so nothing else matches
_owl_load() { # name : reads its rule, once. What is not a letter, digit or _ becomes _ in the function's name
  local f=_owl_${1//[!a-zA-Z0-9_]/_}
  declare -F "$f" >/dev/null || { builtin . "$OWL_HOME/rules/$1.bash" && declare -F "$f" >/dev/null; } || { why="bashowl's rule for $1 is missing or damaged"; return 1; }
}

# An ordinary user may not change everything. When a command would hit such a file, say so: how far it gets is hard to tell.
# n says how long each list was before this command, so that it only looks at what this one added. A rule can add its own check,
# and says in needs what it takes to change a file: folder (a new file takes its place), or nothing for writing into the file itself.
# With "checked" the rule has looked at all of chg by itself. With "either" it writes into the file, or replaces it where it may not.
_owl_allowed() {
  local p d in=("${del[@]:n[0]}" "${make[@]:n[2]}" "${moved[@]:n[4]}" "${back[@]:n[7]}") self=(); local -A seen=()
  case $needs in
    folder) in+=("${over[@]:n[1]}" "${chg[@]:n[3]}") ;;
    checked) self=("${over[@]:n[1]}") ;;
    owner) for p in "${chg[@]:n[3]}"; do _owl_owns "$p" || { why="$p belongs to someone else"; return; }; done ;;
    *) self=("${over[@]:n[1]}" "${chg[@]:n[3]}") ;;
  esac
  if [[ $as ]]; then                                                       # a name you can see may be out of reach for them
    for p in "${args[@]}"; do
      [[ $p == */* || -e $p || -L $p ]] || continue; p=${p%"${p##*[!/]}"}; d=.; [[ $p == */* ]] && d=${p%/*} && d=${d:-/}
      [[ ${seen[$d]} ]] || { seen[$d]=1; [[ -d $d ]] && ! _owl_may x "$d" && { why="$login may not look inside $d"; [[ $d == . ]] && why="$login may not look inside this folder"; return; }; }
    done; seen=()
  fi
  for p in "${self[@]}"; do
    [[ ${swap[$p]} ]] && { in+=("$p"); continue; }
    _owl_may w "$p" && continue
    if [[ $needs == either ]]; then in+=("$p"); else why="you may not change $p"; return; fi
  done
  for p in "${in[@]}"; do
    p=${p%"${p##*[!/]}"}; d=.; [[ $p == */* ]] && d=${p%/*} && d=${d:-/}
    if [[ ! ${seen[$d]} ]]; then
      seen[$d]=1; [[ -d $d ]] && ! _owl_may wx "$d" && { _owl_kernels "$d" && continue
        [[ $d == . ]] && d="this folder"; why="you may not change what is in $d"; return; }
    fi
    [[ -k $d && ( -e $p || -L $p ) ]] && ! _owl_owns_name "$p" && ! _owl_owns "$d" && { why="$p belongs to someone else"; return; }
  done
}

_owl_kernels() { # folder : root can't delete what the kernel puts there, in a container or not, and the row about attached disks says so
  (( ! me )) && [[ $cmd == rm ]] && [[ $1/ == /@(proc|sys)/* || $1 != /* && $(realpath -m -- "$1")/ == /@(proc|sys)/* ]]
}
_owl_owns_name() { if [[ -L $1 ]]; then [[ $(stat -c %u -- "$1") == "$me" ]]; else _owl_owns "$1"; fi; }    # for a link, the link itself

# A disk, folder or file can be attached at a name from somewhere else, as /etc/hosts is in a container. Such a name can't be deleted, renamed
# or replaced, not even by root. Writing into the file works. rm, rmdir, find, sed and shred look at this themselves.
_owl_attached() {
  local p d m mounts=() l=("${del[@]:n[0]}" "${moved[@]:n[4]}" "${back[@]:n[7]}"); local -A names=()
  for p in "${over[@]:n[1]}" "${chg[@]:n[3]}"; do [[ ${swap[$p]} || ( $needs == folder && $cmd != tar ) ]] && l+=("$p"); done
  (( ${#l[@]} )) && [[ $cmd != @(rm|rmdir|find|sed|shred) ]] || return 0
  _owl_load rm && _owl_mounts; for p in "${mounts[@]}"; do names[${p##*/}]=1; done
  for p in "${l[@]}"; do
    d=${p%"${p##*[!/]}"}; d=${d##*/}; [[ $d && ${names[$d]} ]] && _owl_mounted "$p" && { why="${p#./} is attached from somewhere else, so $cmd cannot delete, move or replace it"; return; }
  done
  for (( i = n[4]; i < ${#moved[@]}; i += 2 )); do                         # a folder with a disk in it can move, but only on its own disk
    p=${moved[i]}; [[ -d $p && ! -L $p ]] || continue
    m=$(realpath -- "$p"); [[ " ${mounts[*]}" == *" $m/"* ]] || continue
    d=.; [[ ${moved[i+1]} == */* ]] && d=${moved[i+1]%/*}/
    [[ $(stat -c '%d %m' -- "$p") == $(stat -c '%d %m' -- "$d") ]] || { why="something is attached inside $p, and $d is on another disk"; return; }
  done
}

# ---- 3. Commands without a rule -------------------------------------------------------------------------
# Silence means "this changes nothing". So each of these gets one line, unless it only reads.

_owl_plainly() { # words... : what they stand for, into plain. A word that nobody can know in advance stays as it is, and sets unsure
  local w; plain=() unsure=
  for w in "$@"; do
    if _owl_expand "$w"; then plain+=("${reply[@]}"); elif [[ $why == quiet ]]; then return 1; else why= unsure=1 plain+=("$w"); fi
  done
}
# May each word of plain stand in a command that only reads? one: a pattern for words that are fine alone. two: for options that always
# take the next word with them. most: how many names there may be. Any other word may mean a change.
_owl_fits() {
  local i w names=0
  for (( i = 0; i < ${#plain[@]}; i++ )); do
    w=${plain[i]}
    if [[ $two && $w == @($two) ]]; then (( ++i )); elif [[ $w == @($one) ]]; then [[ $w == -* ]] || (( ++names )); else return 1; fi
  done
  (( names <= ${most:-names} ))
}

# Commands that can change something, used in a way that doesn't. Each line allows only what is sure to read, so one that is missing here
# shows a line too many, and never one too few. A command with a rule needs no line here; git's rule asks for its own.
_owl_reads() {
  local one='!(-*)' two= most= all="${plain[*]}"
  [[ $unsure ]] && return 1
  [[ $all == --@(version|help) && $cmd == @(bash|perl|python|python3*|pip|npm|make|cargo|docker|podman|curl|wget|psql|sqlite3|mysql|mariadb|rsync|zstd|xz|gzip|nano|apt|apt-get|dpkg|systemctl|patch|parted|awk|mawk|git) ]] && return
  [[ $cmd:$all == @(python*:-V|perl:-v|npm:-v|curl:-V|ssh:-V) ]] && return
  case $cmd in
    sort) one='!(-*)|-*([bcCdfghiMnrRsuVz])?([kt]?*)|--@(reverse|unique|numeric-sort|general-numeric-sort|human-numeric-sort|version-sort|month-sort|random-sort|ignore-case|ignore-leading-blanks|dictionary-order|stable|zero-terminated|check|key=*|field-separator=*)'
      two='-*([bcCdfghiMnrRsuVz])[kt]|--key|--field-separator'; _owl_fits ;;
    uniq) one='!(-*)|-+([cdDiuz])|-[fsw]?*|--@(count|repeated|unique|ignore-case|zero-terminated|skip-fields=*|skip-chars=*|check-chars=*)' two='-[fsw]' most=1; _owl_fits ;;
    shuf) one='!(-*)|-+([erz])|-[ni]?*|--@(echo|repeat|zero-terminated|head-count=*|input-range=*)' two='-[ni]'; _owl_fits ;;
    awk | mawk | nawk) # the program may write with > or |, and run commands with system(). @ calls a function by a name made up on the way
      one='!(-*|*[>|@]*|*system*)|-F?*' two='-[Fv]'; _owl_fits ;;
    sdiff | wipefs) _owl_fits ;;                                       # without options, wipefs lists what it finds
    date) one='+*|-[uR]|-I*|-[dr]?*|--@(utc|universal|rfc-email|iso-8601*|rfc-3339=*|date=*|reference=*)' two='-?(u)[dr]|--date|--reference'; _owl_fits ;;
    hostname) one='-[aAdfiIsy]'; _owl_fits ;;
    domainname | nisdomainname | ypdomainname | zramctl) [[ ! $all ]] ;;
    localectl | timedatectl | hostnamectl) [[ $all == ?(status|show|list-*) ]] ;;
    loginctl) [[ $all == ?(@(list-|show-|session-status|user-status|seat-status)*) ]] ;;
    networkctl) [[ $all =~ ^((list|status|lldp)(\ .*)?)?$ ]] ;;
    stty) [[ $all == ?(-a|-g|size|speed) ]] ;;
    history) [[ $all == *([0-9]) ]] ;;
    mount) [[ $all == ?(-l) ]] ;;
    swapon) [[ $all == ?(-s|--show*|--summary) ]] ;;
    losetup) [[ $all == ?(-a|-l|--all|--list) ]] ;;
    hwclock) [[ $all == ?(-r|--show) ]] ;;
    dmesg) one='-+([deHkLPrStTuwWx])|-[lf]?*|--@(ctime|human|follow|follow-new|kernel|userspace|decode|reltime|notime|nopager|raw|color|color=*|level=*|facility=*|since=*|until=*)' two='-[lf]|--@(level|facility|since|until)'; _owl_fits ;;
    ip) [[ $all =~ ^(-(4|6|s|d|br|brief|c|color|o|j|p)\ )*((a|addr|address|l|link|r|ro|route|n|neigh|neighbour|ru|rule|netns)(\ (show|list|ls|lst)(\ .*)?)?|(r|ro|route)\ get\ [^\ ]+)$ ]] ;;
    bridge | tc) [[ $all =~ ^[a-z]+\ (show|list|ls)(\ .*)?$ ]] ;;
    systemctl) [[ $all =~ ^((--(user|system|no-pager|all|full|failed|type=[a-z,]+|state=[a-z,]+)|-a|-l)(\ |$))*((status|show|cat|help|is-active|is-enabled|is-failed|is-system-running|list-[a-z-]+|get-default|show-environment)(\ .*)?)?$ ]] ;;
    service) [[ $all == --status-all || $all =~ ^[^\ -][^\ ]*\ status$ ]] ;;
    journalctl) # the number after -n is optional, so the next word may be an option
      one='!(-*)|-+([abefknqrx])|-[nbopu]?*|--@(since=*|until=*|unit=*|user-unit=*|lines=*|boot=*|output=*|priority=*|grep=*|no-pager|follow|dmesg|reverse|user|system|disk-usage|list-boots|utc|no-hostname|catalog|all|full)'
      two='-*([abefkqrx])[opuSUgt]|--@(since|until|unit|user-unit|output|priority|grep|identifier)'; _owl_fits ;;
    apt) one='!(-*)|-a|--@(installed|upgradable|upgradeable|all-versions|names-only|full)'; [[ ${plain[0]} == @(list|show|search|policy|depends|rdepends) ]] && _owl_fits ;;
    apt-mark) [[ $all =~ ^show(auto|manual|hold|held|install|remove|purge)(\ [^\ -][^\ ]*)*$ ]] ;;
    dpkg) [[ $all =~ ^(-[lLsSpCVIc]|--(list|listfiles|status|search|print-avail|audit|verify|info|contents|get-selections|print-architecture|print-foreign-architectures|compare-versions))(\ .*)?$ ]] ;;
    dpkg-deb) [[ $all =~ ^(-[cIfW]|--(contents|info|field|show))(\ .*)?$ ]] ;;
    update-alternatives) [[ $all =~ ^--(list|display|query|get-selections)(\ [^\ ]+)?$ ]] ;;
    crontab) [[ $all =~ ^(-u\ [^\ ]+\ )?-l$ ]] ;;
    sysctl) one='!(-*|*=*)|-+([aAbeNnX])|--@(all|names|values|ignore)'; (( ${#plain[@]} )) && _owl_fits ;;
    fdisk | parted) [[ $all =~ ^(-l|--list)(\ [^\ -][^\ ]*)*$ ]] ;;
    sfdisk) [[ $all =~ ^(-l|--list|-d|--dump)(\ [^\ -][^\ ]*)*$ ]] ;;
    tune2fs) [[ $all =~ ^-l\ [^\ -][^\ ]*$ ]] ;;
    fuser) one='!(-*)|-+([muvaI4])'; _owl_fits ;;
    chage) [[ $all =~ ^(-l|--list)\ [^\ ]+$ ]] ;;
    passwd) [[ $all =~ ^(-S|--status)(\ [^\ -][^\ ]*)?$ ]] ;;
    ssh-add) [[ $all == -[lL] ]] ;;
    nft) [[ $all =~ ^(-[anj]+\ )*list\ .*$ ]] ;;
    iptables | ip6tables) [[ $all =~ ^(-t\ [a-z]+\ )?(-[nvx]+\ )*-[nvx]*[LS][nvx]*(\ -[nvx]+|\ --line-numbers|\ [A-Za-z][A-Za-z_-]*)*$ ]] ;;
    ufw) [[ $all =~ ^status(\ (verbose|numbered))?$ ]] ;;
    kmod) [[ $all == list ]] ;;
    udevadm) one='!(-*)|-a|--attribute-walk|-[qnp]?*|--@(query|name|path)=*' two='-[qnp]'; [[ ${plain[0]} == @(info|monitor) ]] && _owl_fits ;;
    docker | podman) [[ $all =~ ^((ps|images|logs|inspect|version|info|stats|top|port|history|search|diff|events)(\ .*)?|(container|image|volume|network|system)\ (ls|list|inspect|ps|df|logs)(\ .*)?|compose\ (ps|ls|logs|config|images|top))$ ]] ;;
    pip) _owl_fits && [[ ${plain[0]} == @(list|show|freeze|check) ]] ;;
    npm) _owl_fits && [[ ${plain[0]} == @(ls|list|view|outdated) ]] ;;
    git) # --output writes a file, and grep -O opens a program
      while [[ $all =~ ^(--no-pager|-P|-C\ [^\ ]+)\ (.*)$ ]]; do all=${BASH_REMATCH[2]}; done
      [[ $all != *' --ou'* && ! $all =~ ^grep\ (.*\ )?(-[A-Za-z0-9]*O|--op) ]] &&
        [[ ! $all || $all =~ ^(status|log|diff|show|grep|blame|rev-parse|rev-list|ls-files|ls-tree|describe|shortlog|cat-file|whatchanged|help|version|merge-base|name-rev|for-each-ref|show-ref|check-ignore|count-objects|cherry|range-diff|branch\ --list|tag\ (-l|--list)|config\ (--(global|local|system)\ )?(--get|--get-all|--get-regexp|-l|--list)|stash\ (list|show)|worktree\ list|submodule\ status|remote\ get-url|reflog\ show)(\ .*)?$ ||
          $all =~ ^(tag|remote|reflog|submodule|remote\ -v|config\ [A-Za-z0-9.-]+|branch(\ (-a|-r|-v|-vv|-l|--all|--list|--remotes|--show-current|--merged|--no-merged|--verbose))*)$ && $all != 'config -'* ]] ;;
    *) return 1 ;;
  esac
}

# What a command of kind 5 would run. Nobody can know in advance what that does, unless the code is written out, and looking into that is
# still to come.
_owl_runs() {
  local i w c= takes= skip=0 shell= code= file= inner= odd=
  case $cmd in
    sh | bash | dash | rbash | python | python3* | perl)
      case $cmd in python*) takes=WX c=c ;; perl) takes=I c=eE ;; *) takes=oO c=c shell=1 ;; esac
      for (( i = 0; i < ${#plain[@]}; i++ )); do
        w=${plain[i]}
        if [[ $w == -- ]]; then file=${plain[i+1]}; break
        elif [[ $w == --@(rcfile|init-file) ]]; then (( ++i ))
        elif [[ $w == --* ]]; then odd=1; continue
        elif [[ $shell && $w == -*c* || $w == -*[$c] ]]; then
          [[ $w == -*([cx]) ]] || odd=1
          code=${plain[i+1]}; while [[ $shell && $code == -* ]]; do (( ++i )); odd=1; code=${plain[i+1]}; done; break
        elif [[ $w == -*[$c]?* ]]; then code=${w#*[$c]}; break
        elif [[ $cmd == python* && $w == -m* ]]; then file=${w#-m}; file="the module ${file:-${plain[i+1]}}"; break
        elif [[ $w == [-+]*[$takes] ]]; then odd=1; (( ++i ))
        elif [[ $w != -?* && ! ( $shell && $w == +?* ) ]]; then file=$w; break
        elif [[ $w != -x ]]; then odd=1; fi
      done
      [[ $shell && $code && ! $odd$unsure && $cmd != rbash ]] && { _owl_code "$cmd" "$code"; return; }
      [[ $file == - ]] && file=
      if [[ ! $code$file ]]; then
        if [[ $prev == @('|'|'|&') ]]; then _owl_blind "runs whatever ${source:-comes in} ${source:+prints}"
        elif [[ $stdin == /dev/null ]]; then _owl_blind "runs the text after <<"
        elif [[ $stdin ]]; then file=$stdin
        else _owl_blind "opens $cmd, and what you type in there decides what changes"; fi
      fi ;;
    eval) code="${plain[*]}" ;;
    . | source) file=${plain[0]} ;;
    editor | ex | nano | pico | rnano | rview | vi | view | vim | vim.tiny | sudoedit | visudo) _owl_blind "opens an editor, and what you do in there decides what changes" ;;
    make) _owl_blind "runs what the Makefile says, and bashowl can't look inside" ;;
    awk | mawk | nawk) _owl_blind "this awk program may write files or run commands, and there is no preview for it yet" ;;
    curl | wget | fc | telnet | inetutils-telnet | nc | netcat | nc.traditional | redis-cli) _owl_blind "no preview for $cmd yet" ;;
    exec | nice | timeout | stdbuf | setsid | watch | xargs | chroot | ssh)
      case $cmd in exec) takes=a ;; nice) takes=n ;; timeout) takes=ks skip=1 ;; stdbuf) takes=ioe ;; watch) takes=nq ;; xargs) takes=adEILnPs ;; chroot) skip=1 ;; ssh) takes=BbcDEeFIiJLlmOoPpQRSWw skip=1 ;; *) takes=' ' ;; esac
      for (( i = 0; i < ${#plain[@]}; i++ )); do
        w=${plain[i]}
        if [[ $w == -- ]]; then (( ++i )); break
        elif [[ $w == --*=* || $w == --@(null|no-run-if-empty|verbose|interactive|foreground|preserve-status|differences|color|no-title|beep|errexit|fork|wait|ctty) ]]; then continue
        elif [[ $w == --* ]]; then inner='another command'; break                         # this option may take the next word with it
        elif [[ $w != -?* ]]; then break
        elif [[ $w =~ ^-[^$takes]*[$takes]$ ]]; then (( ++i )); fi
      done
      file=${plain[i+skip-1]}; w=${plain[i+skip]}; [[ $inner ]] || inner="${plain[*]:i+skip}"
      if [[ $cmd == ssh ]]; then
        if [[ $inner ]]; then _owl_cut "$inner"; _owl_blind "runs on ${file:-another computer}: $short"; else _owl_blind "opens a shell on ${file:-another computer}, and what you type in there decides what changes"; fi; return
      fi
      [[ $inner ]] || return                                             # nice alone only prints, and exec alone opens files
      if [[ $cmd != @(exec|chroot) && $inner != *[';&|<>$`(']* && ! $unsure ]]; then bashowl kind "$w"; (( $? == 4 )) && [[ $w != @(less|file|ss|jobs) ]] && return; fi
      _owl_cut "$inner"; _owl_blind "runs $short, and bashowl doesn't look behind $cmd yet"; return ;;
    *) _owl_blind "no preview for $cmd yet, and it can run other code" ;;
  esac
  if [[ $code ]]; then _owl_cut "$code"; _owl_blind "runs this code: $short"
  elif [[ $file ]]; then _owl_cut "$file"; _owl_blind "runs $short, and bashowl can't look inside"; fi
}
_owl_cut() { short=$1; (( ${#short} > 60 )) && short="${short:0:57}..."; }

_owl_unruled() { # words... : after a command that has no rule
  local k w plain=() unsure= short
  bashowl kind "$cmd"; k=$?
  if (( k == 4 )); then                                                  # it reads, but not with each of these options
    [[ $cmd == @(less|file|ss|jobs) ]] || return 0; _owl_plainly "$@" || return
    for w in "${plain[@]}"; do case $cmd:$w in
      less:-[!-]*[oO]* | less:-[oO]* | less:--[lL][oO][gG]-* | file:-*C* | file:--co* | ss:-[!-]*[KD]* | ss:-[KD]* | ss:--k* | ss:--d* | jobs:-x) _owl_blind "no preview for $cmd $w yet"; return ;;
    esac; done; return 0
  fi
  # While the last word may still grow, a name that doesn't exist is just one that isn't finished. Entered like this it does nothing.
  (( ! k && ! $# && ! ${#redir[@]} )) && [[ $OWL_OPEN && $at_end ]] && ! type -t -- "$cmd" >/dev/null && return
  _owl_plainly "$@" || return
  if [[ $cmd == */* ]]; then _owl_cut "$cmd"; _owl_blind "runs $short, and bashowl can't look inside"
  elif _owl_reads; then return 0
  elif (( k == 5 )); then _owl_runs
  elif (( k )); then _owl_blind "no preview for $cmd yet"
  else _owl_cut "$cmd"; _owl_blind "bashowl doesn't know $short, so it can't say what this does"; fi
}

# ---- 4. Walking the line --------------------------------------------------------------------------------

_owl_mark() { local i; for (( i = ${#ways[@]}; i < ${#chg[@]}; i++ )); do ways[i]=$what; done; }   # each name in chg keeps its own what
_owl_count() { count=$(( ${#del[@]} + ${#over[@]} + ${#make[@]} + ${#chg[@]} + ${#moved[@]} + ${#back[@]} + ${#warn[@]} + ${#blind[@]} )); }

_owl_command() { # separator words... : one command from the line
  local lost=$base_lost me=$base_me as=$base_as root=$base_root scrub=$base_scrub masked=$base_masked login=$base_login home= goes= code= shell= rest=() ended= wrapped= theirs_not= from= lean= dashed= plainly= confined=
  local sep=$1 cmd= neg= dead= before count n words=() redir=() m opened=() how=() w i rule asks= stdin= needs= looks= ran= unnamed= outside= alien= given= help= names= tokens=("${@:2}") source=$who path= hup=; shift
  (( $# )) || return
  _owl_count; before=$count; n=(${#del[@]} ${#over[@]} ${#make[@]} ${#chg[@]} ${#moved[@]} ${#warn[@]} ${#note[@]} ${#back[@]} ${#blind[@]})
  [[ $prev == @('|'|'|&') ]] && stdin=/dev/null                           # where its input comes from, if not from the terminal
  while (( $# )); do
    case $1 in
      '>' | '>|' | '>>' | [0-9]'>' | [0-9]'>|' | [0-9]'>>' | '<' | [0-9]'<') [[ $1 == ?(0)'<' ]] && stdin=$2; redir+=("${1#[0-9]}" "$2"); shift ;;
      '&>') if [[ $2 == '>' ]]; then redir+=('>>' "$3"); shift; else redir+=('>' "$2"); fi; shift ;;
      '>&') [[ $2 == [0-9-]* ]] || redir+=('>' "$2"); shift ;;
      '<<<' | '<<' | '<<-') stdin=/dev/null; shift ;;
      [0-9]'<&'*) why="$1 is not covered yet"; return ;;
      '<>') why="<> is not covered yet"; return ;;
      [0-9]'>&'[0-9-]*) ;;
      '(' | ')') why="brackets are not covered yet"; return ;;
      *) words+=("$1") ;;
    esac
    shift
  done
  set -- "${words[@]}"
  while (( $# )); do
    w=${1#\\}; w=${w#/usr}; w=${w#/bin/}
    if [[ $w == @(sudo|doas|su|runuser|pkexec|run0) ]] && { [[ $outside || $w != "$1" ]] || ! { [[ $mine == *" $w "* ]] || declare -F -- "$w" >/dev/null; }; }; then
      outside=$w dashed= plainly=; _owl_load sudo && _owl_wrapper "$@" || return
      [[ $goes ]] && { _owl_go || return; }
      set -- "${rest[@]}"; [[ $ended ]] && break
    elif [[ $1 == env ]]; then
      [[ $2 == -* ]] && { why="$1 $2 is not covered yet"; return; }
      outside=$1 plainly=; shift
    elif [[ $outside && $1 == @(builtin|command|time|!) ]]; then
      type -P "$1" >/dev/null && { why="$outside $1 is not covered yet"; return; }
      ended=unknown; _owl_fails "$1 is built into bash, so $outside cannot run it"; ended=$last; set --; break
    elif [[ $1 == builtin ]]; then
      shift; [[ $1 == -- ]] && shift; (( $# )) || break
      _owl_expand "$1" || return; [[ $'\n'$(compgen -b)$'\n' == *$'\n'"${reply[0]}"$'\n'* ]] || { alien=${reply[0]}; set --; break; }
    elif [[ $1 == command && $2 == -[vV] ]]; then set -- type "${@:3}"; break                 # it only looks the name up
    elif [[ $1 == @(command|nohup|time) && $2 == -* ]]; then
      if [[ $1 == @(command|time) && $2 == @(-p|--) ]]; then set -- "$1" "${@:3}"; else why="$1 $2 is not covered yet"; return; fi
    elif [[ $1 == @(command|nohup|time|!) ]]; then [[ $1 == '!' ]] && neg=1; [[ $1 == nohup ]] && stdin=/dev/null outside=$1 hup=1; [[ $1 == command ]] && plainly=1; shift
    elif [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*\+?= ]]; then
      if [[ $plainly || $outside == @(doas|pkexec|run0|nohup) ]]; then     # only the shell, env and sudo read this as a variable
        ended=fail; _owl_fails "there is no command ${1:0:30}"; set --; break
      fi
      [[ $dashed && $outside == sudo ]] && { why="some versions of sudo look for a command named ${1:0:30} here"; return; }
      (( $# == 1 )) && [[ $sep != '|' ]] && frozen="an earlier part of this line sets a variable first"; given+=" ${1%%[+=]*} "; shift
    else break; fi
  done
  if [[ $1 == @(for|while|until|if|then|else|elif|fi|do|done|case|esac|select|function|'{'|'}'|'[['|coproc) ]]; then why="loops and conditions are not covered yet"; return; fi
  while (( $# )) && [[ ! $cmd ]]; do                                        # $x can be empty, or hold several words: x="rm -f"
    _owl_expand "$1" || return; shift; (( ${#reply[@]} )) || continue
    path=${reply[0]} cmd=${path##*/}; [[ $cmd ]] || break; reply=("${reply[@]:1}"); set -- "${reply[@]@Q}" "$@"
  done
  [[ $path == */* && ${path%/*} != ?(/usr|/usr/local)/?(s)bin ]] && cmd=$path                       # ./mv can be any program
  who=$cmd
  if [[ $frozen ]] && { [[ $code ]] || _owl_knows "$cmd" || (( ${#redir[@]} )); }; then why=$frozen; return; fi
  [[ "${words[*]}" =~ \$\{[^}]*=|\$(\(\(|\[).*(=|\+\+|--) || $cmd == printf && "$*" == *-v* ]] && frozen="an earlier part of this line sets a variable first"
  last=${ended:-unknown} args=(); [[ $alien ]] && _owl_fails "$alien is not built into bash, so builtin will refuse"
  if [[ $code ]]; then cmd=$outside; _owl_load bash && _owl_code "$shell" "$code"
  elif [[ $cmd && ! $outside ]] && { [[ $mine == *" $cmd "* ]] || declare -F -- "$cmd" >/dev/null; }; then
    _owl_knows "$cmd" && { why="$cmd is a function of your own here"; return; }
    frozen="an earlier part of this line runs a function first"
    _owl_blind "runs your own function $cmd, and bashowl can't look inside"
  else
    case $cmd in
      cd)
        _owl_words "$@" || return; reply=("${flags[@]}" "${args[@]}")
        (( ${#reply[@]} )) || reply=("$HOME")                              # also for cd $x, when x is empty
        if [[ ! $outside && $lost ]]; then
          _owl_lost "${reply[@]}" && return; base_lost=
        fi
        if [[ $outside ]]; then
          if type -P cd >/dev/null; then last=maybe; [[ ! $goes$as && -d ${reply[0]} ]] && last=ok; else _owl_fails "cd is built into bash, so $outside cannot run it"; fi
        elif [[ $sep == @('|'|'&'|'|&') ]]; then :
        elif [[ $as ]] && ! _owl_may x "${reply[0]}"; then _owl_fails "you may not open ${reply[0]}"
        elif [[ $inner ]] && { _owl_hidden "${reply[0]}/x" || [[ -d ${reply[0]} && ! -x ${reply[0]} ]] && (( base_me != EUID )); }; then why="you may not look inside ${reply[0]}"; return
        elif [[ $inner ]] && { local whole=1; _owl_anchor 0 0 0 0 0 0 0 0; whole= strayed=1; false; }; then :
        elif builtin cd -- "${reply[0]}" &>/dev/null; then last=ok went=1
        elif [[ -d ${reply[0]} ]]; then _owl_fails "you may not open ${reply[0]}"
        else _owl_fails "there is no folder ${reply[0]}"; fi ;;
      true | : | echo | printf) last=ok ;;
      false) last=fail ;;
      export | declare | typeset | local | readonly | read | mapfile | readarray | unset | eval | source | . | set | shopt | pushd | popd | let | trap | exec | alias | unalias | getopts | umask)
        if [[ $outside ]]; then
          if type -P "$cmd" >/dev/null; then _owl_unruled "$@"; else _owl_fails "$cmd is built into bash, so $outside cannot run it"; fi
        else
        frozen="an earlier part of this line changes the shell first"
        [[ $cmd == @(eval|source|.|exec) ]] && _owl_unruled "$@"; fi ;;
      *) if _owl_knows "$cmd"; then
           if [[ $lost && $cmd != @(bash|sh|dash) ]]; then _owl_all "$@" || return; set -- "${reply[@]@Q}"; _owl_lost "${reply[@]}" && return; fi
           _owl_load "$cmd" || return; rule=_owl_${cmd//[!a-zA-Z0-9_]/_} last=ok
           case $cmd in                                                    # may it change something, if not now, then with one file more?
             find) [[ "$*" =~ -(delete|exec|ok|fprint|fls) ]] && acts=1 ;;
             git) [[ "$*" =~ (^| )(status|log|diff|show|blame|grep|branch)( |$) ]] || acts=1 ;;
             *) acts=1 ;;
           esac
           $rule "$@"; elif [[ $cmd ]]; then _owl_unruled "$@"; fi ;;
    esac
  fi
  [[ $why || ! $rule ]] || _owl_attached
  [[ ! $why ]] && (( me )) && { _owl_allowed; [[ ! $why && $rule ]] && declare -F "${rule}_allowed" >/dev/null && "${rule}_allowed"; }
  [[ ! $why && $rule ]] && (( me == 0 || me == 65534 )) && _owl_load chmod && _owl_weak && _owl_strangers "$@"
  [[ ! $why ]] && (( me != EUID )) && _owl_unsure_names
  [[ $lost && ! $why ]] && for w in "${del[@]:n[0]}" "${over[@]:n[1]}" "${make[@]:n[2]}" "${chg[@]:n[3]}" "${moved[@]:n[4]}" "${back[@]:n[7]}"; do
    [[ $w == /* ]] || { why="$lost, and you may not look in there"; return; }
  done
  [[ $from ]] && { _owl_load bash && _owl_anchor "${n[@]}"; builtin cd -- "$from" || why="this folder cannot be opened again"; }
  if [[ $theirs_not ]]; then                                               # what the rules call "you" is whoever runs the command
    [[ $why == "you may not"* ]] && why="$login${why#you}"; for (( i = n[6]; i < ${#note[@]}; i++ )); do [[ ${note[i]} == "you may not"* ]] && note[i]="$login${note[i]#you}"; done
  fi
  [[ $why ]] && return
  _owl_inside
  if [[ $hup && $cmd && $sep != @('|'|'|&') ]]; then                       # on a terminal, nohup writes to a file
    for w in "${tokens[@]}"; do [[ $w == @(?(1)@('>'|'>|'|'>>')|'&>'|'>&') ]] && hup=; done
    [[ $hup ]] && note+=("what it prints goes to the end of nohup.out")
  fi
  [[ $neg ]] && case $last in ok) last=fail ;; fail) last=ok ;; esac
  _owl_mark; m=(${#del[@]} ${#over[@]} ${#make[@]} ${#chg[@]} ${#moved[@]} ${#warn[@]} ${#note[@]} ${#back[@]} ${#blind[@]})
  for (( i = 0; i < ${#redir[@]}; i += 2 )); do _owl_redirect "${redir[i]}" "${redir[i+1]}"; [[ $why || $dead ]] && return; done
  _owl_count; (( count > before )) && (( steps++ ))
}

_owl_inside() { # is there a command inside a word, as in $(...)?
  reply=(); bashowl runs "${tokens[@]}" && _owl_blind "${reply[0]:0:40} runs too, and bashowl doesn't look inside yet"
}
# looks=. from a rule says that the command reads what is in its files, so a > that empties one of them under another name changes what it does.
# In place of the dot can be one more file that it reads.
_owl_redirect() { # operator word
  local op=$1 w=$2 d p k lost keys=() me=$base_me as=$base_as                   # the shell opens it, before sudo even starts
  [[ $w ]] || return; _owl_expand "$w" || return
  (( ${#reply[@]} == 1 )) || { why="$w is not a single file name"; return; }
  w=${reply[0]}; lost=$base_lost; [[ $lost ]] && _owl_lost "$w" && return
  if [[ $op == '<' ]]; then
    if [[ ! -e $w ]]; then (( me != EUID )) && _owl_hidden "$w" && return  # unless an earlier > has just made it
      _owl_once "$w" "${opened[@]}" || return; for p in "${keys[@]:1}"; do [[ $p == "${keys[0]}" ]] && return; done; _owl_dead "$w does not exist"
    elif ! _owl_may r "$w"; then _owl_dead "${base_login:-you} may not read $w${wrapped:+, and $wrapped does not cover the < part}"; fi
    return
  fi
  if [[ -d $w ]]; then _owl_dead "$w is a folder"; return; fi
  [[ -c $w || -b $w || -p $w || $w == /dev/* ]] && return
  if [[ $w == */* && ! -d ${w%/*}/ ]]; then (( me != EUID )) && _owl_hidden "$w" && return; _owl_dead "there is no folder ${w%/*}"; return; fi
  if [[ -L $w ]]; then [[ -e $w ]] || { why="$w is a broken link"; return; }; w=$(realpath -- "$w"); w=${w#"$PWD"/}; fi
  d=.; [[ $w == */* ]] && d=${w%/*} && d=${d:-/}
  [[ -e $w ]] || (( base_me == EUID )) || { _owl_hidden "$w" && return; }
  if ! if [[ -e $w ]]; then _owl_may w "$w"; else _owl_may wx "$d"; fi; then
    [[ $why ]] || _owl_dead "${base_login:-you} may not write to $w${wrapped:+, and $wrapped does not cover the $op part}"; return
  fi
  _owl_knows "$cmd" || args=()
  [[ $ran ]] && { _owl_meets "$w" && return; args=(); }
  [[ $looks && -e $w ]] && for p in "$looks" "${args[@]}"; do              # a link, or a second name of the same file
    [[ $p -ef $w ]] && { why="$w is also among the files $cmd works on"; return; }
  done
  _owl_once "$w" "${opened[@]}" "${args[@]}" || return; k=${keys[0]}
  for p in "${args[@]}"; do                                                # a link to a folder, where the command goes through it
    [[ -L ${p%"${p##*[!/]}"} && -d $p && ( $p == */ || $cmd != @(rm|mv|ln|unlink|rmdir) ) && $k/ == "$(realpath -- "$p")"/* ]] && { why="$w is also among the files $cmd works on"; return; }
  done
  for (( d = 1; d < ${#keys[@]}; d++ )); do
    p=${keys[d]}
    if (( d > ${#opened[@]} )); then                                       # bash opens it before the command looks at its files
      [[ $k/ == "$p"/* ]] && { why="$w is also among the files $cmd works on"; return; }
    elif [[ $p == "$k" ]]; then                                            # opened twice in this command, as in > a 2> a
      [[ -o noclobber || $op != '>>' && ${how[d-1]} == '>>' ]] && why="$w is opened twice here"; return
    fi
  done
  [[ $unnamed ]] && (( m[0] + m[3] > n[0] + n[3] )) && { why="$cmd may change $w too"; return; }
  opened+=("$w") how+=("$op")
  if [[ ! -e $w ]]; then make+=("$w")
  elif [[ $op == '>>' ]]; then chg+=("$w"); what='the end of'; _owl_mark
  elif [[ -o noclobber && $op != *'|' ]]; then _owl_dead "noclobber is on and $w exists"
  else over+=("$w"); [[ " ${note[*]}" == *" > empties the file first"* ]] || note+=("> empties the file first"); fi
}
_owl_dead() { # reason : bash cannot open the file, so the whole command never starts
  del=("${del[@]:0:n[0]}" "${del[@]:m[0]}") over=("${over[@]:0:n[1]}" "${over[@]:m[1]}") make=("${make[@]:0:n[2]}" "${make[@]:m[2]}") chg=("${chg[@]:0:n[3]}" "${chg[@]:m[3]}") ways=("${ways[@]:0:n[3]}" "${ways[@]:m[3]}")
  back=("${back[@]:0:n[7]}" "${back[@]:m[7]}") moved=("${moved[@]:0:n[4]}" "${moved[@]:m[4]}") blind=("${blind[@]:0:n[8]}" "${blind[@]:m[8]}") warn=("${warn[@]:0:n[5]}" "${warn[@]:m[5]}") note=("${note[@]:0:n[6]}" "${note[@]:m[6]}")
  _owl_inside; _owl_fails "$1, so ${cmd:-this} will not run"; dead=1                           # bash runs $(...) before it opens the file
}

_owl_merge() { # a file that several parts of the line write is still one file, as in tee a < b | cat >> a
  local i n=${#over[@]} m=${#make[@]} x=() y=() z=() s=() keys=(); local -A seen=()
  (( n + m + ${#chg[@]} > 1 )) || return; _owl_once "${over[@]}" "${make[@]}" "${chg[@]}" || return
  for i in "${!over[@]}"; do [[ ${seen[/${keys[i]}]} ]] || x+=("${over[i]}"); seen[/${keys[i]}]=1; done
  for i in "${!make[@]}"; do [[ ${seen[/${keys[n+i]}]} ]] || y+=("${make[i]}"); seen[/${keys[n+i]}]=1; done
  for i in "${!chg[@]}"; do
    [[ ${seen[/${keys[n+m+i]}]} && ${ways[i]} == 'the '@(end|text)' of' || ${seen[${ways[i]}/${keys[n+m+i]}]} ]] && continue
    seen[${ways[i]}/${keys[n+m+i]}]=1 z+=("${chg[i]}") s+=("${ways[i]}")
  done
  over=("${x[@]}") make=("${y[@]}") chg=("${z[@]}") ways=("${s[@]}")
}
_owl_walk_line() { # words... : every command of a line
  local tok=("$@") n=$# i w seg=() prev= i0
  for (( i = 0; i <= n; i++ )); do
    w=${tok[i]-;}; [[ $w == '#'* ]] && { i=$n; w=';'; }            # a comment ends the line
    case $w in
      ';' | '&&' | '||' | '|' | '|&' | '&' | ';;' | $'\n')
        if [[ $prev == '&&' && $last == fail ]]; then (( ${#seg[@]} )) && note+=("so the part after && will not run")
        elif [[ $prev == '||' && $last == ok ]]; then :
        elif [[ $prev == @('&&'|'||') && $last == maybe ]]; then why="the part before $prev may end with an error"
        else
          (( i >= n )) && at_end=1
          _owl_count; i0=$count; _owl_command "$w" "${seg[@]}"; _owl_count
          [[ $prev == '||' && $last_before == unknown && $count -gt $i0 ]] && note+=("only if the part before || fails")
        fi
        [[ $prev$w == '|&' ]] && (( ! ${#seg[@]} )) && w='|'                 # |& arrives in two pieces
        last_before=$last prev=$w seg=(); [[ $why ]] && break ;;
      *) seg+=("$w") ;;
    esac
  done
}

_owl_main() {
  local seg=() args=() flags=() reply=() found=() del=() over=() make=() chg=() ways=() moved=() back=() warn=() note=() blind=() empty=() grave=() top=() old=() new=()
  local -A kind=() size=() swap=()
  shopt -u nocasematch                                               # -a and -A are not the same option
  local w IFS=$' \t\n' mine=                                         # words are still split with your own IFS
  for w in find stat diff sed tar git lsblk realpath ps pgrep command_not_found_handle; do
    declare -F "$w" >/dev/null && { mine+=" $w "; unset -f "$w"; }    # look things up with the real tools
  done
  local why= what= flat= walk= stay_on= more=0 lines=0 sample= steps=0 frozen= human= last=ok last_before=ok count who= at_end= went= acts=
  local base_me=$EUID base_as= base_root= base_scrub= base_masked= base_login= base_lost= inner= began=$PWD strayed= depth=0 behind=
  _owl_walk_line "${OWL_TOK[@]}"
  (( steps > 1 )) && [[ ! $why && ! $went ]] && _owl_merge                # after a cd, the same name can be another file
  _owl_count; (( more && count + ${#note[@]} == 0 )) && [[ ! $why ]] && why="some of these files could not be read"
  (( steps > 1 && count > ${#blind[@]} )) && note+=("each part is judged on your files as they are now")
  (( more )) && [[ $behind ]] && note+=("this runs with $behind, so there may be more than I can see")
  if (( ${#empty[@]} )) && (( ${#del[@]} + ${#over[@]} + ${#chg[@]} + ${#moved[@]} + ${#warn[@]} )); then warn=("${empty[0]} is empty here" "${warn[@]}"); fi
  _owl_print
  [[ $OWL_PLAIN ]] || printf '=\n'                                     # tells the plugin that nothing broke on the way
  return 0
}

# ---- 5. The report: one row per line, "colour<tab>text" ------------------------------------------------------

_owl_say() { local t=${2//[$'\n\t']/?}; if [[ $OWL_PLAIN ]]; then printf '%s\n' "$t"; else printf '%s\t%s\n' "$1" "$t"; fi; }
_owl_human() { # bytes -> human
  local b=$1 u=0 d=0 U=(B KB MB GB TB)
  while (( b >= 1000 && u < 4 )); do d=$(( b % 1000 / 100 )); b=$(( b / 1000 )); (( u++ )); done
  if (( u )); then human="$b.$d ${U[u]}"; else human="$b B"; fi
}
_owl_line() { # colour verb path...
  local c=$1 verb=$2 p files=0 links=0 dirs=0 bytes=0 ask=() s; shift 2; (( $# )) || return
  for p in "$@"; do
    case ${kind[$p]} in
      d) (( dirs++ )) ;;
      '') if [[ -d $p && ! -L $p ]]; then (( dirs++ )); else (( files++ )); [[ -f $p ]] && ask+=("$p"); fi ;;
      l) if [[ $verb == creates ]]; then (( links++ )); else (( files++, bytes += ${size[$p]:-0} )); fi ;;
      *) (( files++ )); (( bytes += ${size[$p]:-0} )) ;;
    esac
  done
  if (( ${#ask[@]} )); then while read -r s; do (( bytes += s )); done < <(stat -c %s -- "${ask[@]}" 2>/dev/null); fi
  s=$verb; (( more )) && s+=" at least"
  (( files )) && { s+=" $files file"; (( files > 1 )) && s+=s; }
  (( links )) && { (( files )) && { (( dirs )) && s+=, || s+=" and"; }; s+=" $links link"; (( links > 1 )) && s+=s; }
  (( files + links && dirs )) && s+=" and"
  (( dirs )) && { s+=" $dirs folder"; (( dirs > 1 )) && s+=s; }
  [[ $verb != creates && $verb != cuts* ]] && (( bytes )) && { _owl_human $bytes; s+=" ($human)"; }
  s+=":"
  for p in "${@:1:5}"; do while [[ $p == ./*[!/]* ]]; do p=${p#./}; p=${p#"${p%%[!/]*}"}; done; [[ -n $HOME && $HOME != / && $p == "$HOME"/* ]] && p="~/${p#"$HOME"/}"; s+=" $p "; done
  (( $# > 5 )) && s+=" and $(( $# - 5 )) more"
  _owl_say "$c" "${s% }"
}
_owl_print() {
  local w i s now later left
  if [[ $BASHOWL_RAW ]]; then                                   # for the tests
    [[ $why ]] && { printf 'why\t%s\n' "$why"; return; }
    for w in "${del[@]}"; do printf 'del\t%s\n' "$w"; done; for w in "${over[@]}"; do printf 'over\t%s\n' "$w"; done
    for w in "${make[@]}"; do printf 'make\t%s\n' "$w"; done; for i in "${!chg[@]}"; do printf 'chg\t%s\t%s\n' "${chg[i]}" "${ways[i]}"; done
    for (( i = 0; i < ${#moved[@]}; i += 2 )); do printf 'move\t%s\t%s\n' "${moved[i]}" "${moved[i+1]}"; done
    for (( i = 0; i < ${#back[@]}; i += 2 )); do printf 'back\t%s\t%s\n' "${back[i]}" "${back[i+1]}"; done
    (( more )) && printf 'more\n'
    for w in "${blind[@]}"; do printf 'blind\t%s\n' "$w"; done
    for w in "${note[@]}"; do printf 'note\t%s\n' "$w"; done; for w in "${warn[@]}"; do printf 'warn\t%s\n' "$w"; done; return
  fi
  [[ $why == quiet ]] && return
  [[ $why ]] && { (( ${#empty[@]} )) && _owl_say r "${empty[0]} is empty here"
    (( ${#top[@]} )) && grave+=("includes top-level system folders: ${top[*]:0:6}")
    for w in "${grave[@]}"; do _owl_say r "$w"; done; _owl_say d "no preview: $why"; return; }
  for w in "${warn[@]}"; do _owl_say r "$w"; done
  _owl_line r deletes "${del[@]}"
  if (( ${#moved[@]} == 2 )); then _owl_say p "moves ${moved[0]} to ${moved[1]}"
  elif (( ${#moved[@]} == 4 )) && [[ ${moved[0]} == "${moved[3]}" ]]; then _owl_say p "${moved[0]} and ${moved[1]} change places"
  elif (( ${#moved[@]} )); then _owl_say p "moves $(( ${#moved[@]} / 2 )) items to ${moved[1]%/*}/"; fi
  _owl_line r overwrites "${over[@]}"
  if (( ${#back[@]} == 2 )); then _owl_say g "keeps the old ${back[0]#./} as ${back[1]#./}"
  elif (( ${#back[@]} )); then _owl_say g "keeps $(( ${#back[@]} / 2 )) old files under new names, such as ${back[1]#./}"; fi
  _owl_line g creates "${make[@]}"
  while (( ${#chg[@]} )); do                                               # one row for each kind of change
    what=${ways[0]} now=() later=() left=()
    for i in "${!chg[@]}"; do if [[ ${ways[i]} == "$what" ]]; then now+=("${chg[i]}"); else later+=("${chg[i]}") left+=("${ways[i]}"); fi; done
    chg=("${later[@]}") ways=("${left[@]}")
    if [[ $what == 'the text of' ]] && (( lines )); then
      s="changes $lines line"; (( lines > 1 )) && s+=s; s+=" in ${#now[@]} file"; (( ${#now[@]} > 1 )) && s+=s
      _owl_say y "$s: ${now[*]:0:5}"
      (( ${#old[@]} )) && _owl_say r "  - ${old[0]}"; (( ${#new[@]} )) && _owl_say g "  + ${new[0]}"
    elif [[ $what == @(throws|cuts|empties)* ]]; then _owl_line r "$what" "${now[@]}"
    else _owl_line y "changes $what" "${now[@]}"; fi
  done
  for w in "${blind[@]:0:3}"; do _owl_say d "$w"; done
  (( ${#blind[@]} > 3 )) && _owl_say d "and $(( ${#blind[@]} - 3 )) more parts of this line have no preview"
  for w in "${note[@]:0:3}"; do _owl_say d "$w"; done
}
END_OF_THIS_PART
}
file_commands() { cat <<'END_OF_THIS_PART'
# Every command we know, one on each line: its name, kind, whether bashowl supports it today, its package, and a note if there is one.
# The kinds are in CONTRIBUTING.md. "yes", "partly" and "no" are explained in docs/coverage.md.
# A star after the package: it comes only as a recommendation. "built-in": it is a part of bash and has no file.
# The names are in the order of the alphabet, and capitals don't matter.
# After a change, run "make lists". It writes the tables in docs/coverage.md and the numbers in README.md.

# In a standard Debian 13
.                    5 no     built-in             makes later parts of the line "no preview"
:                    4 yes    built-in
[                    4 yes    coreutils
accessdb             1 no     man-db
add-shell            1 no     debianutils
addgroup             1 no     adduser
adduser              1 no     adduser
agetty               5 no     util-linux
alias                4 yes    built-in             changes only this shell
apropos              4 yes    man-db
apt                  2 no     apt                  -s only simulates, as in apt-get
apt-cache            4 yes    apt
apt-cdrom            1 no     apt
apt-config           4 yes    apt
apt-extracttemplates 1 no     apt-utils
apt-ftparchive       1 no     apt-utils
apt-get              2 no     apt                  -s only simulates, needs no root, about 20 ms
apt-listchanges      4 yes    apt-listchanges
apt-mark             1 no     apt
apt-sortpkgs         1 no     apt-utils
arch                 4 yes    coreutils
arpd                 5 no     iproute2
awk                  5 no     mawk                 print > file writes; system() runs code
b2sum                4 yes    coreutils
badblocks            1 no     e2fsprogs            only -w and -n write
base32               4 yes    coreutils
base64               4 yes    coreutils
basename             4 yes    coreutils
basenc               4 yes    coreutils
bash                 5 partly bash                 bash -c is looked into, and other options and scripts get a line
bashbug              4 yes    bash
bg                   4 yes    built-in
bind                 4 yes    built-in             changes only this shell
biosdecode           4 yes    dmidecode
bits                 4 yes    util-linux-extra
blkdeactivate        3 no     dmsetup*
blkdiscard           1 no     util-linux
blkid                4 yes    util-linux
blkpr                1 no     util-linux-extra
blkzone              1 no     util-linux
blockdev             1 no     util-linux           only the --set, --flushbufs and --rereadpt options
break                4 yes    built-in
bridge               3 no     iproute2
bsd-mailx            5 no     bsd-mailx*
builtin              5 partly built-in             only looks at the command behind it
bunzip2              1 partly bzip2                every option; still to come with 0.6: behind sudo -u and the like
busctl               5 no     systemd
bzcat                4 yes    bzip2
bzcmp                4 yes    bzip2
bzdiff               4 yes    bzip2
bzegrep              4 yes    bzip2
bzexe                1 no     bzip2
bzfgrep              4 yes    bzip2
bzgrep               4 yes    bzip2
bzip2                1 partly bzip2                every option; still to come with 0.6: behind sudo -u and the like
bzip2recover         1 no     bzip2
bzless               4 yes    bzip2
bzmore               4 yes    bzip2
c_rehash             1 no     openssl
caller               4 yes    built-in
capsh                5 no     libcap2-bin
captoinfo            4 yes    ncurses-bin
cat                  4 yes    coreutils
catman               1 no     man-db
cd                   4 yes    built-in             followed, so a later part of the line is judged in the right folder
cfdisk               1 no     fdisk                asks for each step
chage                1 no     passwd
chardet              4 yes    python3-chardet
chardetect           4 yes    python3-chardet
chattr               1 no     e2fsprogs
chcon                1 no     coreutils
chcpu                1 no     util-linux
chfn                 1 no     passwd
chgpasswd            1 no     passwd
chgrp                1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like; links inside a folder with -R -H are declined
chmem                1 no     util-linux
chmod                1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like, and warnings for system folders
choom                3 no     util-linux           or runs a command with these settings
chown                1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like, and warnings for system folders; links inside a folder with -R -H are declined
chpasswd             1 no     passwd
chroot               5 no     coreutils
chrt                 3 no     util-linux           or runs a command with these settings
chsh                 1 no     passwd
cksum                4 yes    coreutils
clear                4 yes    ncurses-bin
clear_console        4 yes    bash
cmp                  4 yes    diffutils
col                  4 yes    bsdextrautils
colcrt               4 yes    bsdextrautils
colrm                4 yes    bsdextrautils
column               4 yes    bsdextrautils
comm                 4 yes    coreutils
command              5 partly built-in             only looks at the command behind it
compgen              4 yes    built-in
complete             4 yes    built-in             changes only this shell
compopt              4 yes    built-in             changes only this shell
continue             4 yes    built-in
corelist             4 yes    perl
coresched            5 no     util-linux-extra
cp                   1 partly coreutils            every option; not yet checked in root's shell and behind sudo. --reflink, and several names that have to do with each other with some options, are declined
cpan                 5 no     perl
cpan5.40-x86_64-linux-gnu 5 no     libperl5.40
cpio                 1 no     cpio
cron                 5 no     cron
crontab              1 no     cron                 -r deletes all your timed jobs without asking; -l only reads
csplit               1 no     coreutils
ctrlaltdel           1 no     util-linux-extra
ctstat               4 yes    iproute2
cut                  4 yes    coreutils
dash                 5 partly dash                 the same as sh
date                 1 no     coreutils            only -s changes something
dbus-cleanup-sockets 1 no     dbus-bin
dbus-daemon          5 no     dbus-daemon
dbus-monitor         4 yes    dbus-bin
dbus-run-session     5 no     dbus-daemon
dbus-send            5 no     dbus-bin
dbus-update-activation-environment 1 no     dbus-bin
dbus-uuidgen         1 no     dbus-bin
dcb                  3 no     iproute2
dd                   1 partly coreutils            writing into part of a file is declined
deb-systemd-helper   1 no     init-system-helpers
deb-systemd-invoke   3 no     init-system-helpers
debconf              5 no     debconf
debconf-apt-progress 5 no     debconf
debconf-communicate  1 no     debconf
debconf-copydb       1 no     debconf
debconf-escape       4 yes    debconf
debconf-set-selections 1 no     debconf
debconf-show         4 yes    debconf
debianbts            4 yes    python3-debianbts
debugfs              1 no     e2fsprogs            only with -w
declare              4 yes    built-in
delgroup             1 no     adduser
deluser              1 no     adduser
delv                 4 yes    bind9-dnsutils
depmod               1 no     kmod
devlink              3 no     iproute2
df                   4 yes    coreutils
dh_bash-completion   1 no     bash-completion
dhcpcd               5 no     dhcpcd-base
diff                 4 yes    diffutils
diff3                4 yes    diffutils
dig                  4 yes    bind9-dnsutils
dir                  4 yes    coreutils
dircolors            4 yes    coreutils
dirname              4 yes    coreutils
dirs                 4 yes    built-in
disown               4 yes    built-in             changes only this shell
dmesg                1 no     util-linux           only -c, -C and the console options
dmidecode            4 yes    dmidecode
dmsetup              3 no     dmsetup*
dmstats              4 yes    dmsetup*
dnsdomainname        4 yes    hostname
dnstap-read          4 yes    bind9-dnsutils
domainname           1 no     hostname             only with a new name
dotlockfile          1 no     liblockfile-bin
dpkg                 2 no     dpkg                 --dry-run (also --no-act) only simulates
dpkg-deb             1 no     dpkg                 -x and -e unpack; -b makes a package
dpkg-divert          1 no     dpkg
dpkg-maintscript-helper 1 no     dpkg
dpkg-preconfigure    5 no     debconf
dpkg-query           4 yes    dpkg
dpkg-realpath        4 yes    dpkg
dpkg-reconfigure     5 no     debconf
dpkg-split           1 no     dpkg
dpkg-statoverride    1 no     dpkg
dpkg-trigger         1 no     dpkg
du                   4 yes    coreutils
dumpe2fs             4 yes    e2fsprogs
e2freefrag           4 yes    e2fsprogs
e2fsck               1 no     e2fsprogs            -n only reads
e2image              1 no     e2fsprogs
e2label              1 no     e2fsprogs
e2mmpstatus          4 yes    e2fsprogs
e2scrub              1 no     e2fsprogs
e2scrub_all          1 no     e2fsprogs
e2undo               1 no     e2fsprogs
e4crypt              1 no     e2fsprogs
e4defrag             1 no     e2fsprogs
echo                 4 yes    coreutils
editor               5 no     nano                 an editor: what changes is decided inside it
egrep                4 yes    grep
enable               4 yes    built-in             changes only this shell
enc2xs               1 no     perl
encguess             4 yes    perl
enosys               5 no     util-linux-extra
env                  5 partly coreutils            options are declined
envsubst             4 yes    gettext-base
eqn                  4 yes    groff-base
eval                 5 no     built-in             makes later parts of the line "no preview"
ex                   5 no     vim-tiny             an editor: what changes is decided inside it
exec                 5 no     built-in             makes later parts of the line "no preview"
exicyclog            1 no     exim4-base*
exigrep              4 yes    exim4-base*
exim                 5 no     exim4-daemon-light*
exim4                5 no     exim4-daemon-light*
exim_checkaccess     4 yes    exim4-base*
exim_convert4r4      1 no     exim4-base*
exim_dbmbuild        1 no     exim4-base*
exim_dumpdb          4 yes    exim4-base*
exim_fixdb           1 no     exim4-base*
exim_id_update       1 no     exim4-base*
exim_lock            5 no     exim4-base*
exim_msgdate         4 yes    exim4-base*
exim_tidydb          1 no     exim4-base*
eximstats            4 yes    exim4-base*
exinext              4 yes    exim4-base*
exipick              4 yes    exim4-base*
exiqgrep             4 yes    exim4-base*
exiqsumm             4 yes    exim4-base*
exit                 4 yes    built-in
exiwhat              4 yes    exim4-base*
expand               4 yes    coreutils
expiry               1 no     passwd
export               4 yes    built-in             changes only this shell
expr                 4 yes    coreutils
factor               4 yes    coreutils
fadvise              1 no     util-linux-extra
faillock             1 no     libpam-modules-bin   only --reset changes something
fallocate            1 no     util-linux
false                4 yes    coreutils
fc                   5 no     built-in             runs an earlier command again
fdisk                1 no     fdisk                asks for each step; -l only reads
fg                   4 yes    built-in
fgrep                4 yes    grep
file                 4 yes    file
filefrag             4 yes    e2fsprogs
fincore              4 yes    util-linux-extra
find                 1 partly findutils            every option but -exec and -ok, which need 0.5; still to come with 0.6: root's shell. With -delete, -files0-from, links with -L and a few mixes are declined
findfs               4 yes    util-linux
findmnt              4 yes    util-linux
flock                5 no     util-linux
fmt                  4 yes    coreutils
fold                 4 yes    coreutils
free                 4 yes    procps
fsck                 1 no     util-linux           -N only shows what would run
fsck.cramfs          1 no     util-linux-extra
fsck.ext2            1 no     e2fsprogs            -n only reads
fsck.ext3            1 no     e2fsprogs            -n only reads
fsck.ext4            1 no     e2fsprogs            -n only reads
fsck.minix           1 no     util-linux-extra
fsfreeze             1 no     util-linux
fstab-decode         5 no     sysvinit-utils
fstrim               1 no     util-linux
fuser                3 no     psmisc*              only -k stops programs
genl                 4 yes    iproute2
geqn                 4 yes    groff-base
getcap               4 yes    libcap2-bin
getconf              4 yes    libc-bin
getent               4 yes    libc-bin
getopt               4 yes    util-linux
getopts              4 yes    built-in
getpcaps             4 yes    libcap2-bin
gettext              4 yes    gettext-base
gettext.sh           4 yes    gettext-base
getty                5 no     util-linux
gpasswd              1 no     passwd
gpic                 4 yes    groff-base
grep                 4 yes    grep
groff                5 no     groff-base
grog                 4 yes    groff-base
grops                4 yes    groff-base
grotty               4 yes    groff-base
groupadd             1 no     passwd
groupdel             1 no     passwd
groupmod             1 no     passwd
groups               4 yes    coreutils
grpck                1 no     passwd               -r only reads
grpconv              1 no     passwd
grpunconv            1 no     passwd
gtbl                 4 yes    groff-base
gunzip               1 partly gzip                 every option; still to come with 0.6: behind sudo -u and the like
gzexe                1 no     gzip
gzip                 1 partly gzip                 every option; still to come with 0.6: behind sudo -u and the like
h2ph                 1 no     perl
h2xs                 1 no     perl
halt                 3 no     systemd-sysv         the whole machine
hardlink             1 no     util-linux
hash                 4 yes    built-in             changes only this shell
hd                   4 yes    bsdextrautils
head                 4 yes    coreutils
help                 4 yes    built-in
helpztags            1 no     vim-common
hexdump              4 yes    bsdextrautils
history              1 no     built-in             -c forgets the list, -w writes it to a file
host                 4 yes    bind9-host
hostid               4 yes    coreutils
hostname             1 no     hostname             only with a new name
hostnamectl          1 no     systemd              only the set commands
hwclock              1 no     util-linux-extra     --show only reads
i386                 5 no     util-linux
iconv                4 yes    libc-bin
iconvconfig          1 no     libc-bin
id                   4 yes    coreutils
ifdown               3 no     ifupdown
ifquery              4 yes    ifupdown
ifup                 3 no     ifupdown
inetutils-telnet     5 no     inetutils-telnet
infocmp              4 yes    ncurses-bin
infotocap            4 yes    ncurses-bin
init                 3 no     systemd-sysv         the whole machine
insmod               3 no     kmod
install              1 partly coreutils            every option; not yet checked in root's shell and behind sudo. -s on what isn't a program, --strip-program, -C with -p or with two files of one name, and -d with a mode that closes the way to a later name are declined
installkernel        1 no     debianutils
instmodsh            1 no     perl
invoke-rc.d          3 no     init-system-helpers
ionice               3 no     util-linux           or runs a command with these settings
ip                   3 no     iproute2             show commands only read
ipcmk                1 no     util-linux
ipcrm                3 no     util-linux
ipcs                 4 yes    util-linux
ischroot             4 yes    debianutils
isosize              4 yes    util-linux
jobs                 4 yes    built-in
join                 4 yes    coreutils
journalctl           1 no     systemd              only --vacuum, --rotate, --flush and such
json_pp              4 yes    perl
kernel-install       1 no     systemd
kill                 3 partly procps               the shell's own kill
killall              3 partly psmisc*              only one name
killall5             3 no     sysvinit-utils
kmod                 3 no     kmod
last                 4 yes    wtmpdb
ld.so                5 no     libc-bin
ldattach             1 no     util-linux
ldconfig             1 no     libc-bin
ldd                  4 yes    libc-bin
less                 4 yes    less
lessecho             4 yes    less
lessfile             4 yes    less
lesskey              1 no     less
lesspipe             4 yes    less
let                  4 yes    built-in
lexgrog              4 yes    man-db
lft                  4 yes    traceroute
lft.db               4 yes    traceroute
libnetcfg            4 yes    perl
link                 1 no     coreutils
linux32              5 no     util-linux
linux64              5 no     util-linux
ln                   1 partly coreutils            every option; not yet checked in root's shell and behind sudo
lnstat               4 yes    iproute2
local                4 yes    built-in
locale               4 yes    libc-bin
locale-gen           1 no     locales
localectl            1 no     systemd              only the set commands
localedef            1 no     libc-bin
logger               1 no     bsdutils
login                5 no     login
loginctl             3 no     systemd              status and list commands only read
logname              4 yes    coreutils
logout               4 yes    built-in             changes only this shell
logrotate            2 no     logrotate            -d only simulates
logsave              5 no     logsave
look                 4 yes    bsdextrautils
losetup              3 no     mount
ls                   4 yes    coreutils
lsattr               4 yes    e2fsprogs
lsb_release          4 yes    lsb-release*
lsblk                4 yes    util-linux
lscpu                4 yes    util-linux
lsfd                 4 yes    util-linux-extra
lsipc                4 yes    util-linux
lsirq                4 yes    util-linux-extra
lslocks              4 yes    util-linux
lslogins             4 yes    util-linux
lsmem                4 yes    util-linux
lsmod                4 yes    kmod
lsns                 4 yes    util-linux
lsof                 4 yes    lsof
lspci                4 yes    pciutils
lzcat                4 yes    xz-utils
lzcmp                4 yes    xz-utils
lzdiff               4 yes    xz-utils
lzegrep              4 yes    xz-utils
lzfgrep              4 yes    xz-utils
lzgrep               4 yes    xz-utils
lzless               4 yes    xz-utils
lzma                 1 partly xz-utils             every option; still to come with 0.6: behind sudo -u and the like
lzmainfo             4 yes    xz-utils
lzmore               4 yes    xz-utils
Mail                 5 no     bsd-mailx*
mail                 5 no     bsd-mailx*
mailq                4 yes    exim4-daemon-light*
mailtest             5 no     exim4-base*
mailx                5 no     bsd-mailx*
man                  4 yes    man-db
man-recode           1 no     man-db
mandb                1 no     man-db
manpath              4 yes    man-db
mapfile              4 yes    built-in
mawk                 5 no     mawk                 print > file writes; system() runs code
mcookie              4 yes    util-linux
md5sum               4 yes    coreutils
mdig                 4 yes    bind9-dnsutils
mkdir                1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like
mke2fs               1 no     e2fsprogs            -n only simulates
mkfifo               1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like
mkfs                 1 no     util-linux
mkfs.bfs             1 no     util-linux-extra
mkfs.cramfs          1 no     util-linux-extra
mkfs.ext2            1 no     e2fsprogs            -n only simulates
mkfs.ext3            1 no     e2fsprogs            -n only simulates
mkfs.ext4            1 no     e2fsprogs            -n only simulates
mkfs.minix           1 no     util-linux-extra
mkhomedir_helper     1 no     libpam-modules-bin
mklost+found         1 no     e2fsprogs
mknod                1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like
mkswap               1 no     util-linux
mktemp               1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like
modinfo              4 yes    kmod
modprobe             3 no     kmod                 -n only simulates
more                 4 yes    util-linux
mount                3 no     mount                without names it only lists
mountpoint           4 yes    util-linux
mt                   1 no     cpio
mt-gnu               1 no     cpio
mv                   1 partly coreutils            every option; not yet checked in root's shell and behind sudo. Several names that have to do with each other are declined with -b and -u
namei                4 yes    util-linux
nano                 5 no     nano                 an editor: what changes is decided inside it
nawk                 5 no     mawk                 print > file writes; system() runs code
nc                   5 no     netcat-traditional
nc.traditional       5 no     netcat-traditional
neqn                 4 yes    groff-base
netcat               5 no     netcat-traditional
networkctl           3 no     systemd              status and list commands only read
newaliases           1 no     exim4-daemon-light*
newgrp               5 no     login
newusers             1 no     passwd
nft                  2 no     nftables             -c only checks, but it may need root
ngettext             4 yes    gettext-base
nice                 5 no     coreutils
nisdomainname        1 no     hostname             only with a new name
nl                   4 yes    coreutils
nohup                5 partly coreutils            only looks at the command behind it
nologin              4 yes    login
normalizer           1 no     python3-charset-normalizer
nproc                4 yes    coreutils
nroff                4 yes    groff-base
nsenter              5 no     util-linux
nslookup             4 yes    bind9-dnsutils
nstat                4 yes    iproute2
nsupdate             1 no     bind9-dnsutils
numfmt               4 yes    coreutils
od                   4 yes    coreutils
openssl              1 no     openssl              -out writes a file
ownership            4 yes    dmidecode
pager                4 yes    util-linux
pam-auth-update      1 no     libpam-runtime
pam_getenv           4 yes    libpam-runtime
pam_namespace_helper 5 no     libpam-modules-bin
pam_timestamp_check  4 yes    libpam-modules-bin
partx                1 no     util-linux           only -a, -d and -u
passwd               1 no     passwd
paste                4 yes    coreutils
pathchk              4 yes    coreutils
pdb3                 5 no     python3
pdb3.13              5 no     python3.13
peekfd               4 yes    psmisc*
perl                 5 no     perl-base            -i changes files; the code can be anything
perl5.40-x86_64-linux-gnu 5 no     libperl5.40
perl5.40.1           5 no     perl-base
perlbug              5 no     perl
perldoc              4 yes    perl
perlivp              5 no     perl
perlthanks           5 no     perl
pgrep                4 yes    procps
pic                  4 yes    groff-base
pico                 5 no     nano                 an editor: what changes is decided inside it
piconv               1 no     perl
pidof                4 yes    sysvinit-utils
pidwait              4 yes    procps
ping                 4 yes    iputils-ping
ping4                4 yes    iputils-ping
ping6                4 yes    iputils-ping
pinky                4 yes    coreutils
pipesz               1 no     util-linux-extra
pivot_root           1 no     util-linux
pkill                3 partly procps               only by name, -f and -x
pl2pm                1 no     perl
pldd                 4 yes    libc-bin
pmap                 4 yes    procps
pod2html             1 no     perl
pod2man              1 no     perl
pod2text             4 yes    perl
pod2usage            4 yes    perl
podchecker           4 yes    perl
popd                 4 yes    built-in             changes only this shell
poweroff             3 no     systemd-sysv         the whole machine
pr                   4 yes    coreutils
preconv              4 yes    groff-base
printenv             4 yes    coreutils
printf               4 yes    coreutils
prlimit              3 no     util-linux           or runs a command with these settings
prove                5 no     perl
prtstat              4 yes    psmisc*
ps                   4 yes    procps
pslog                4 yes    psmisc*
pstree               4 yes    psmisc*
pstree.x11           4 yes    psmisc*
ptar                 1 no     perl
ptardiff             4 yes    perl
ptargrep             4 yes    perl
ptx                  4 yes    coreutils
pushd                4 yes    built-in             changes only this shell
pwck                 1 no     passwd               -r only reads
pwconv               1 no     passwd
pwd                  4 yes    coreutils
pwdx                 4 yes    procps
pwhistory_helper     4 yes    libpam-modules-bin
pwunconv             1 no     passwd
py3clean             1 no     python3-minimal
py3compile           1 no     python3-minimal
py3versions          4 yes    python3-minimal
pydoc3               4 yes    python3
pydoc3.13            4 yes    python3.13
pygettext3           1 no     python3
pygettext3.13        1 no     python3.13
python3              5 no     python3-minimal
python3.13           5 no     python3.13-minimal
querybts             4 yes    reportbug
rbash                5 no     bash
rdma                 3 no     iproute2
read                 4 yes    built-in
readarray            4 yes    built-in
readlink             4 yes    coreutils
readonly             4 yes    built-in
readprofile          1 no     util-linux
realpath             4 yes    coreutils
reboot               3 no     systemd-sysv         the whole machine
remove-shell         1 no     debianutils
rename.ul            1 no     util-linux
renice               3 no     bsdutils
reportbug            5 no     reportbug
reset                1 no     ncurses-bin
resize2fs            1 no     e2fsprogs
resizepart           1 no     util-linux-extra
return               4 yes    built-in
rev                  4 yes    util-linux
rgrep                4 yes    grep
rm                   1 partly coreutils            every option; not yet checked in root's shell and behind sudo. -r on a folder you may not read is declined
rmail                5 no     exim4-daemon-light*
rmdir                1 partly coreutils            every option; not yet checked in root's shell and behind sudo
rmmod                3 no     kmod
rmt                  5 no     tar
rmt-tar              5 no     tar
rnano                5 no     nano                 an editor: what changes is decided inside it
routel               4 yes    iproute2
rsmtp                5 no     exim4-daemon-light*
rtacct               4 yes    iproute2
rtcwake              1 no     util-linux
rtmon                4 yes    iproute2
rtstat               4 yes    iproute2
run-parts            5 no     debianutils
run0                 5 partly systemd              -g, -i, --machine and --property are declined
runcon               5 no     coreutils
runlevel             4 yes    systemd-sysv
runq                 5 no     exim4-daemon-light*
runuser              5 partly util-linux           -u is declined
rview                5 no     vim-tiny             an editor opened for reading
savelog              1 no     debianutils
scp                  1 no     openssh-client       can replace files on both sides
script               5 no     bsdutils
scriptlive           5 no     bsdutils
scriptreplay         5 no     bsdutils
sdiff                1 no     diffutils            only -o writes a file
sed                  1 partly sed                  every option; still to come with 0.6: root's shell. Scripts that run programs (e), read line by line (R) or come from a pipe are declined
select-editor        1 no     sensible-utils
sendmail             5 no     exim4-daemon-light*
sensible-browser     5 no     sensible-utils
sensible-editor      5 no     sensible-utils
sensible-pager       4 yes    sensible-utils
sensible-terminal    5 no     sensible-utils
seq                  4 yes    coreutils
service              3 no     init-system-helpers
set                  4 yes    built-in             changes only this shell
setarch              5 no     util-linux
setcap               1 no     libcap2-bin
setpci               1 no     pciutils
setpriv              5 no     util-linux
setsid               5 no     util-linux
setterm              1 no     util-linux
sfdisk               1 no     fdisk                -l and -d only read; --no-act only simulates
sftp                 1 no     openssh-client       asks for each step; -b reads a list
sg                   5 no     login
sh                   5 partly dash                 sh -c is looked into, unless bash may read it in another way
sha1sum              4 yes    coreutils
sha224sum            4 yes    coreutils
sha256sum            4 yes    coreutils
sha384sum            4 yes    coreutils
sha512sum            4 yes    coreutils
shadowconfig         1 no     passwd
shasum               4 yes    perl
shift                4 yes    built-in
shopt                4 yes    built-in             changes only this shell
shred                1 partly coreutils            every option; not yet checked in root's shell and behind sudo. --random-source with a normal file is declined
shuf                 1 no     coreutils            only -o writes a file
shutdown             3 no     systemd-sysv         the whole machine
skill                3 no     procps
slabtop              4 yes    procps
sleep                4 yes    coreutils
snice                3 no     procps
soelim               4 yes    groff-base
sort                 1 no     coreutils            only -o writes a file
source               5 no     built-in             makes later parts of the line "no preview"
splain               4 yes    perl
split                1 no     coreutils
sqv                  4 yes    sqv
ss                   4 yes    iproute2
ssh                  5 no     openssh-client       the command behind it runs on another computer
ssh-add              1 no     openssh-client
ssh-agent            5 no     openssh-client
ssh-argv0            5 no     openssh-client
ssh-copy-id          1 no     openssh-client
ssh-keygen           1 no     openssh-client       can replace a key
ssh-keyscan          4 yes    openssh-client
start-stop-daemon    5 no     dpkg
stat                 4 yes    coreutils
stdbuf               5 no     coreutils
streamzip            4 yes    perl
stty                 1 no     coreutils
su                   5 partly util-linux           -m, -p, -g, -G and -w are declined
sulogin              5 no     util-linux
sum                  4 yes    coreutils
suspend              4 yes    built-in
swaplabel            1 no     util-linux
swapoff              3 no     mount
swapon               3 no     mount                --show only lists
switch_root          5 no     util-linux
sync                 4 yes    coreutils
sysctl               1 no     procps               only -w, -p and name=value
syslog2eximlog       1 no     exim4-base*
systemctl            3 no     systemd              status, show and list commands only read
systemd-ac-power     4 yes    systemd
systemd-analyze      4 yes    systemd
systemd-ask-password 4 yes    systemd
systemd-cat          5 no     systemd
systemd-cgls         4 yes    systemd
systemd-cgtop        4 yes    systemd
systemd-confext      1 no     systemd
systemd-creds        1 no     systemd
systemd-cryptenroll  1 no     systemd-cryptsetup*
systemd-cryptsetup   3 no     systemd-cryptsetup*
systemd-delta        4 yes    systemd
systemd-detect-virt  4 yes    systemd
systemd-escape       4 yes    systemd
systemd-firstboot    1 no     systemd
systemd-hwdb         1 no     udev
systemd-id128        4 yes    systemd
systemd-inhibit      5 no     systemd
systemd-machine-id-setup 1 no     systemd
systemd-mount        3 no     systemd
systemd-notify       1 no     systemd
systemd-path         4 yes    systemd
systemd-run          5 no     systemd
systemd-socket-activate 5 no     systemd
systemd-stdio-bridge 5 no     systemd
systemd-sysext       1 no     systemd
systemd-sysusers     1 no     systemd
systemd-tmpfiles     1 no     systemd
systemd-tty-ask-password-agent 5 no     systemd
systemd-umount       3 no     systemd
systemd-vpick        4 yes    systemd
tabs                 1 no     ncurses-bin
tac                  4 yes    coreutils
tail                 4 yes    coreutils
tar                  1 partly tar                  every option; still to come with 0.6: behind sudo -u and the like; archives in several parts, -g when unpacking, -K and --same-owner are declined
tarcat               4 yes    tar
taskset              3 no     util-linux           or runs a command with these settings
tbl                  4 yes    groff-base
tc                   3 no     iproute2
tcptraceroute        4 yes    traceroute
tcptraceroute.db     4 yes    traceroute
tee                  1 partly coreutils
telinit              3 no     systemd-sysv         the whole machine
telnet               5 no     inetutils-telnet
tempfile             1 no     debianutils
test                 4 yes    coreutils
tic                  1 no     ncurses-bin
timedatectl          1 no     systemd              only the set commands
timeout              5 no     coreutils
times                4 yes    built-in
tipc                 3 no     iproute2
tload                4 yes    procps
toe                  4 yes    ncurses-bin
top                  4 yes    procps
touch                1 partly coreutils            every option; still to come with 0.6: behind sudo -u and the like
tput                 4 yes    ncurses-bin
tr                   4 yes    coreutils
traceproto           4 yes    traceroute
traceproto.db        4 yes    traceroute
traceroute           4 yes    traceroute
traceroute-nanog     4 yes    traceroute
traceroute.db        4 yes    traceroute
traceroute6          4 yes    traceroute
traceroute6.db       4 yes    traceroute
trap                 4 yes    built-in             changes only this shell
troff                4 yes    groff-base
true                 4 yes    coreutils
truncate             1 partly coreutils            every option but -o; still to come with 0.6: behind sudo -u and the like
tset                 1 no     ncurses-bin
tsort                4 yes    coreutils
tty                  4 yes    coreutils
tune2fs              1 no     e2fsprogs            -l only reads
type                 4 yes    built-in
typeset              4 yes    built-in
tzselect             4 yes    libc-bin
ucf                  1 no     ucf
ucfq                 4 yes    ucf
ucfr                 1 no     ucf
uclampset            3 no     util-linux           or runs a command with these settings
udevadm              3 no     udev                 info and monitor only read
ul                   4 yes    bsdextrautils
ulimit               4 yes    built-in             changes only this shell
umask                4 yes    built-in             changes only this shell
umount               3 no     mount
unalias              4 yes    built-in             changes only this shell
uname                4 yes    coreutils
uncompress           1 partly gzip                 every option; still to come with 0.6: behind sudo -u and the like
unexpand             4 yes    coreutils
uniq                 1 no     coreutils            a second name is the output file
unix_chkpwd          4 yes    libpam-modules-bin
unix_update          1 no     libpam-modules-bin
unlink               1 partly coreutils            every option; not yet checked in root's shell and behind sudo
unlzma               1 partly xz-utils             every option; still to come with 0.6: behind sudo -u and the like
unset                4 yes    built-in             changes only this shell
unshare              5 no     util-linux
unxz                 1 partly xz-utils             every option; still to come with 0.6: behind sudo -u and the like
update-alternatives  1 no     dpkg
update-ca-certificates 1 no     ca-certificates
update-exim4.conf    1 no     exim4-config*
update-exim4.conf.template 1 no     exim4-config*
update-locale        1 no     locales
update-passwd        1 no     base-passwd
update-pciids        1 no     pciutils
update-rc.d          1 no     init-system-helpers
update-shells        1 no     debianutils
uptime               4 yes    procps
useradd              1 no     passwd
userdel              1 no     passwd
usermod              1 no     passwd
users                4 yes    coreutils
validlocale          4 yes    locales
varlinkctl           5 no     systemd
vdir                 4 yes    coreutils
vdpa                 3 no     iproute2
vi                   5 no     vim-tiny             an editor: what changes is decided inside it
view                 5 no     vim-tiny             an editor opened for reading; it can still write
vigr                 1 no     passwd
vim.tiny             5 no     vim-tiny             an editor: what changes is decided inside it
vipw                 1 no     passwd
vmstat               4 yes    procps
vpddecode            4 yes    dmidecode
w                    4 yes    procps
wait                 4 yes    built-in
waitpid              4 yes    util-linux-extra
wall                 4 yes    bsdutils
watch                5 no     procps
wc                   4 yes    coreutils
wdctl                4 yes    util-linux
wget                 5 no     wget                 writes the file it downloads, named by the address or by -O
whatis               4 yes    man-db
whereis              4 yes    util-linux
which                4 yes    debianutils
which.debianutils    4 yes    debianutils
whiptail             4 yes    whiptail
who                  4 yes    coreutils
whoami               4 yes    coreutils
wipefs               1 no     util-linux
wtmpdb               1 no     wtmpdb
x86_64               5 no     util-linux
xargs                5 no     findutils            the command behind it can be read, the names only when it runs
xauth                1 no     xauth*
xsubpp               1 no     perl
xxd                  1 no     xxd*                 a second name is the output file
xz                   1 partly xz-utils             every option; still to come with 0.6: behind sudo -u and the like
xzcat                4 yes    xz-utils
xzcmp                4 yes    xz-utils
xzdiff               4 yes    xz-utils
xzegrep              4 yes    xz-utils
xzfgrep              4 yes    xz-utils
xzgrep               4 yes    xz-utils
xzless               4 yes    xz-utils
xzmore               4 yes    xz-utils
yes                  4 yes    coreutils
ypdomainname         1 no     hostname             only with a new name
zcat                 4 yes    gzip
zcmp                 4 yes    gzip
zdiff                4 yes    gzip
zdump                4 yes    libc-bin
zegrep               4 yes    gzip
zfgrep               4 yes    gzip
zforce               1 no     gzip
zgrep                4 yes    gzip
zic                  1 no     libc-bin
zipdetails           4 yes    perl
zless                4 yes    gzip
zmore                4 yes    gzip
znew                 1 no     gzip
zramctl              1 no     util-linux           only with a size, -f or -r

# Not installed by default, but named in the roadmap or part of a family it names
7z                   1 no     7zip
cargo                5 no     cargo                building runs build.rs
createdb             3 no     postgresql-client-common
curl                 5 no     curl                 -o and -O write a file; piped into a shell it runs code
doas                 5 yes    opendoas
docker               3 no     docker-cli           run, exec and build run other code
dropdb               3 no     postgresql-client-common
git                  1 partly git                  clean, reset --hard, checkout --, restore and branch -D
grub-install         1 no     grub2-common
ip6tables            3 no     iptables
iptables             3 no     iptables
make                 5 no     make                 even make -n can run parts of the Makefile
mariadb              5 no     mariadb-client-core  mysql is the same program
mkfs.btrfs           1 no     btrfs-progs
mkfs.vfat            1 no     dosfstools
mkfs.xfs             1 no     xfsprogs
mysql                5 no     mariadb-client
npm                  5 no     npm                  installing can run the package's own code
parted               1 no     parted
patch                2 no     patch                --dry-run changes nothing
pip                  5 no     python3-pip          installing can run the package's own code
pkexec               5 yes    pkexec
podman               3 no     podman               run, exec and build run other code
psql                 5 no     postgresql-client-common with -c, the statement is in the command
python               5 no     python3              on Debian the name is python3; python comes from python-is-python3
redis-cli            5 no     redis-tools          FLUSHALL and DEL lose data
rsync                2 no     rsync                --dry-run changes nothing, but a remote side needs the network
sqlite3              5 no     sqlite3              a statement on the command line can be read
sudo                 5 partly sudo                 -b, -D, -g, -P, -R, -r, -t, -T and -U are declined
sudoedit             5 no     sudo
ufw                  2 no     ufw                  has --dry-run
unzip                1 partly unzip                every option; still to come with 0.6: behind sudo -u and the like; archives with a password, -M, -B, -L, -U, -: and -^ are declined
unzstd               1 partly zstd                 every option; still to come with 0.6: behind sudo -u and the like
update-grub          1 no     grub2-common
update-initramfs     1 no     initramfs-tools
vim                  5 no     vim                  an editor: what changes is decided inside it
visudo               5 no     sudo
zip                  1 partly zip                  every option; still to come with 0.6: behind sudo -u and the like; -F, -A, -J, -U, -FS, -@, -s, -lf, -o and -TT are declined
zstd                 1 partly zstd                 every option; still to come with 0.6: behind sudo -u and the like; --filelist, --rm with -c and a few more are declined
zstdmt               1 partly zstd                 as zstd, with all cores
END_OF_THIS_PART
}
file_rules() { # folder : one file for each command
cat > "$1/bash.bash" <<'END_OF_THIS_PART' || return
# bash: runs a script, or with -c the code after it, which is previewed when no other option is there
# kind: 5
# options: -e, -i, -l, -u, -v, -x, --login, --noprofile, --norc, --posix, -o pipefail
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ bash -c 'rm a.log'
#   deletes 1 file (10 B): a.log
#   $ bash -c 'cd old; rm a.log; touch new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ bash -c "rm -rf $nothing/"
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ bash -c 'x=a.log; rm $x'
#   no preview: an earlier part of this line sets a variable first
#   $ bash -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ bash -c 'aws s3 rm x'
#   bashowl doesn't know aws, so it can't say what this does
#   $ bash -c 'cat a.log' > new
#   creates 1 file: new
#   $ bash -c 'cat a.log'
#   $ bash -ec 'rm a.log; rm b.log'
#   runs this code: rm a.log; rm b.log
#   $ bash old/a.log
#   runs old/a.log, and bashowl can't look inside
#   $ bash
#   opens bash, and what you type in there decides what changes

_owl_bash() {
  last=unknown; _owl_plainly "$@" || return
  _owl_reads || _owl_runs
}

# ---- What looks into code, for everything that gives some to a shell ----

# Looks into code that another shell would run, as with sudo bash -c '...'. This goes on in a copy of its own, because that shell has neither
# our variables nor our options, and it may go to another folder. What it finds comes back as: a list's name, how many words, the words.
_owl_code() { # shell code
  local r=() i k end before_steps=$steps
  (( depth < 4 )) || { why="this is too deep inside other commands"; return; }
  [[ -x $1 || $1 != */* ]] || { _owl_fails "there is no $1"; return; }
  ran=$2; readarray -d '' -t r < <(_owl_other_shell "$@")
  [[ ${#r[@]} -gt 0 && ${r[-1]} == done ]] || { why="this took too long, or something went wrong"; return; }
  for (( i = 0; i < ${#r[@]} - 1; i = end )); do
    end=$(( i + 2 + r[i+1] )); (( end > i + 2 )) || continue                # an array is slow when it is read back and forth
    case ${r[i]} in
      kinds) for (( k = i + 2; k < end; k += 3 )); do kind[${r[k]}]=${r[k+1]} size[${r[k]}]=${r[k+2]}; done ;;
      why | last | sample | behind | acts) printf -v "${r[i]}" %s "${r[i+2]}" ;;
      more | lines | steps) printf -v "${r[i]}" %s $(( ${r[i]} + r[i+2] )) ;;
      *) local -n _into=${r[i]}; _into+=("${r[@]:i+2:r[i+1]}") ;;
    esac
  done
  (( ${#r[@]} && steps > before_steps )) && (( steps-- ))                  # this whole command counts once more at its end
}
_owl_meets() { # file : a > or >> has opened it before this code starts. Does the code work on it, too?
  local p words keys=()
  [[ $acts ]] || (( m[0] + m[1] + m[2] + m[3] + m[4] > n[0] + n[1] + n[2] + n[3] + n[4] )) || return   # rm x changes nothing when x is not there, but > x makes it
  if [[ $ran != *["*?[~\$\`"]* && $ran != *"${1##*/}"* && ! $ran =~ (^|[^[:alnum:]_])(cd|find|git)([^[:alnum:]_]|$) ]]; then
    read -r -d '' -a words <<<"${ran//[\'\";&|()<>]/ }"
    words+=("${del[@]:n[0]}" "${over[@]:n[1]}" "${make[@]:n[2]}" "${chg[@]:n[3]}" "${moved[@]:n[4]}")
    for p in "${words[@]}"; do [[ -L ${p%"${p##*[!/]}"} ]] && words+=("$(realpath -m -- "$p")"); done     # rm -r link/ empties the folder behind it
    _owl_once "$1" "${words[@]}" || return 0
    for p in "${keys[@]:1}"; do [[ ${keys[0]}/ == "$p"/* ]] && break; p=; done; [[ $p ]] || return
  fi
  why="the code may work on $1 too, and the shell opens that first"
}
_owl_send() { printf '%s\0' "$1" $(( $# - 1 )) "${@:2}"; }
_owl_other_shell() { # shell code : runs in the copy
  local _w _names=() _p
  del=() over=() make=() chg=() ways=() moved=() back=() warn=() note=() blind=() empty=() grave=() top=() old=() new=() more=0 lines=0 steps=0 acts= prev= last=ok last_before=ok frozen= args=() redir=()
  base_me=$me base_as=$as base_root=$root base_scrub=$scrub base_masked=$masked base_login=${as:+$login} base_lost=$lost inner=1 began=$PWD; (( depth++ ))
  _owl_enter "$@" && { reply=(); if bashowl split "$2"; then _owl_walk_line "${reply[@]}"; else why="more than one line is not covered yet"; fi; }
  [[ $strayed ]] && _owl_anchor 0 0 0 0 0 0 0 0
  for _p in "${del[@]}" "${over[@]}" "${make[@]}" "${chg[@]}" "${moved[@]}" "${back[@]}"; do [[ ${kind[$_p]} ]] && _names+=("$_p" "${kind[$_p]}" "${size[$_p]}"); done
  _owl_send kinds "${_names[@]}"
  for _w in del over make chg ways moved back warn note blind empty grave top old new; do local -n _list=$_w; _owl_send $_w "${_list[@]}"; done
  for _w in last more lines sample steps behind acts; do _owl_send $_w "${!_w}"; done; [[ $why ]] && _owl_send why "$why"
  printf 'done\0'
}
_owl_enter() { # shell code : takes on the variables and options that this shell would have
  local w=$1 c=$2 names=() f IFS=:
  [[ $w == */* ]] || for f in $PATH; do [[ -f ${f:-.}/$w && -x ${f:-.}/$w ]] && { w=${f:-.}/$w; break; }; done; IFS=$' \t\n'
  if [[ $w -ef $BASH || $w -ef /bin/bash ]]; then w=bash; elif [[ $w -ef /bin/dash || $w -ef /usr/bin/dash ]]; then w=dash; fi
  case $w:${1##*/} in
    bash:bash) ;;
    dash:* | bash:sh) # sh knows less than bash, and reads some of this in another way
      [[ $c != *@('{'|'['|'?'|'&>'|'>&'[!0-9-]|"$'"|'<<<'|'<('|'>('|'|&'|'~+'|'~-'|'+=')* && ! $c =~ (^|[;&|[:space:]])(time|builtin|source|function|select|coproc|declare|typeset|let|shopt|pushd|popd)([[:space:]]|$) ]] || { why="sh may read this in another way than bash"; return 1; } ;;
    *) why="bashowl does not know the shell $1"; return 1 ;;
  esac
  for w in BASHOPTS SHELLOPTS BASH_ENV POSIXLY_CORRECT; do [[ ! $scrub && ${!w@a} == *x* ]] && { why="$w changes how the other shell works"; return 1; }; done
  while [[ $c =~ \$\{?[!#]?([A-Za-z_][A-Za-z0-9_]*)(.*)$ ]]; do names+=("${BASH_REMATCH[1]}") c=${BASH_REMATCH[2]}; done
  for w in $(compgen -A function); do [[ $w == _owl_* || ! $scrub && $(declare -Fp "$w" 2>/dev/null) == 'declare -'*x* ]] || unset -f "$w"; done
  [[ $scrub ]] && mine=
  bashowl forget; [[ $lean ]] && unset TMPDIR
  [[ $2 == *"~-"* || $lost && $2 == *"~+"* ]] && { why="~+ or ~- is only known once it runs"; return 1; }
  for w in "${names[@]}"; do
    case $w in
      HOME) [[ $home ]] && continue ;; PWD) [[ $lost ]] || continue ;; USER | LOGNAME) [[ $scrub && $home ]] && continue ;;
      PATH | SHELL | TERM | MAIL | UID | EUID | PPID | GROUPS | *RANDOM | SECONDS | EPOCH* | LINENO | SHLVL | OLDPWD | LANG* | LC_* | HOST* | MACHTYPE | OSTYPE | BASH* | OPT* | IFS | PS4 | SUDO_* | DOAS_* | PKEXEC_* | XDG_* | DBUS_* | INVOCATION_ID | DISPLAY | XAUTHORITY) ;;
      *) [[ $given != *" $w "* ]] || { why="$w is set just for this command"; return 1; }
         [[ $scrub ]] || { ! grep -qsE "^(export )?$w=" /etc/environment && continue; }
         reply=(); bashowl expand "\"\$$w\""; [[ ! ${reply[0]} && ! ( $scrub != sudo && $goes ) ]] && ! grep -qsE "^(export )?$w=" /etc/environment && continue
         why="${scrub:-$outside} may not pass \$$w on"; return 1 ;;
    esac
    why="\$$w is only known once it runs"; return 1
  done
  empty=(); [[ $scrub ]] && bashowl forget all
  [[ $home ]] && HOME=$home; [[ $scrub ]] && USER=$login LOGNAME=$login
  shopt -u dotglob extglob failglob globstar nocaseglob nocasematch nullglob; shopt -s globasciiranges; set +f +C -B
}
_owl_anchor() { # where the lists began : a name relative to this folder is written out, because the line goes on in another one
  local _name _i _p _q _at=("$@") _j=0
  for _name in del over make chg moved '' '' back; do
    if [[ $_name ]]; then
      local -n _list=$_name
      for (( _i = _at[_j]; _i < ${#_list[@]}; _i++ )); do
        _p=${_list[_i]} _q=$_p; [[ $_p == /* ]] || _q=${PWD%/}/${_p#./}
        [[ $whole ]] || _q=${_q#"${from:-$began}"/}; [[ $_q != "$_p" ]] || continue; _list[_i]=$_q; [[ ${kind[$_p]} ]] && kind[$_q]=${kind[$_p]} size[$_q]=${size[$_p]}; [[ ${swap[$_p]} ]] && swap[$_q]=1
      done
    fi
    (( ++_j ))
  done
  for _i in "${!args[@]}"; do [[ ${args[_i]} == /* ]] || args[_i]=$PWD/${args[_i]}; done
}

# In code that runs as somebody else, a wildcard stands for what they can see. Is that what we see too?
_owl_unseen() { # word
  local d=. f=("${reply[@]}") ok=; [[ $1 == */* ]] && d=${1%/*} && d=${d:-/}
  if [[ $d != *[*?[]* ]] && bashowl expand "$d"; then
    ok=1; for d in "${reply[@]}"; do [[ -d $d ]] || { _owl_hidden "$d/x" && return 1; continue; }; [[ -r $d && -x $d ]] && _owl_may rx "$d" || ok=; done
  fi
  reply=("${f[@]}"); [[ $ok ]] || why="bashowl can't see what ${1:0:30} stands for there"; [[ $ok ]]
}
END_OF_THIS_PART
cat > "$1/bunzip2.bash" <<'END_OF_THIS_PART' || return
# bunzip2: unpacks files that bzip2 made, and puts each in the place of the old one
# kind: 1
# options: -c, -d, -z, -f, -t, -k, -s, -q, -1, -9, -v, -h, --stdout, --decompress, --compress, --force, --test, --keep, --small,
#     --quiet, --exponential, --repetitive-best, --repetitive-fast, --fast, --best, --verbose, --help
# declined: -L, -V, --version, --license
# folder: for x in a b c; do echo $x > $x; bzip2 $x; done; echo new > b; head -c 20 a.bz2 > cut.bz2; cp a.bz2 plain; mkdir d; cp a.bz2 d.bz2; cp a.bz2 secret.bz2; chmod 0 secret.bz2; cp a.bz2 'my file.bz2'
# examples:
#   $ bunzip2 a.bz2
#   deletes 1 file (39 B): a.bz2
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ bunzip2 -k a.bz2 "my file.bz2"
#   creates 2 files: a  my file
#   $ bunzip2 b.bz2
#   b exists, so bunzip2 leaves it alone
#   $ bunzip2 -f b.bz2 c.bz2
#   deletes 2 files (78 B): b.bz2  c.bz2
#   overwrites 1 file (4 B): b
#   creates 1 file: c
#   each new file holds what was in the old one
#   $ bunzip2 plain
#   deletes 1 file (39 B): plain
#   creates 1 file: plain.out
#   plain does not end in .bz2, so bunzip2 adds .out to the name
#   the new file holds what was in the old one
#   $ bunzip2 cut.bz2
#   cut.bz2 is not a file bunzip2 can unpack
#   $ bunzip2 a.bz2 cut.bz2
#   no preview: one of these files is damaged or something else, and bunzip2 may stop there
#   $ bunzip2 -f d.bz2
#   no preview: d is a folder, and bunzip2 deletes it if it is empty
#   $ bunzip2 secret.bz2
#   you may not read secret.bz2
#   $ bunzip2 a
#   a does not exist
#   $ bunzip2 -c a.bz2 > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ bunzip2 -t a.bz2

_owl_bunzip2() { _owl_load bzip2 && _owl_bunzip2 "$@"; }
END_OF_THIS_PART
cat > "$1/bzip2.bash" <<'END_OF_THIS_PART' || return
# bzip2: compresses files, and puts each new file in the place of the old one
# kind: 1
# options: -c, -d, -z, -f, -t, -k, -s, -q, -1, -9, -v, -h, --stdout, --decompress, --compress, --force, --test, --keep, --small,
#     --quiet, --exponential, --repetitive-best, --repetitive-fast, --fast, --best, --verbose, --help
# declined: -L, -V, --version, --license
# folder: mkdir -p old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo old > c.log; bzip2 -k c.log; echo new > c.log; ln -s a.log link; echo 5 > hard; ln hard hard2; echo nothing > broken.bz2; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; bzip2 web.tar; mv web.tar.bz2 web.tbz
# examples:
#   $ bzip2 a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.bz2
#   the new file holds what was in the old one
#   $ bzip2 -k a.log b.log
#   creates 2 files: a.log.bz2  b.log.bz2
#   $ bzip2 c.log
#   c.log.bz2 exists, so bzip2 leaves it alone
#   $ bzip2 -f c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (42 B): c.log.bz2
#   the new file holds what was in the old one
#   $ bzip2 -d web.tbz
#   deletes 1 file (39 B): web.tbz
#   creates 1 file: web.tar
#   the new file holds what was in the old one
#   $ bzip2 -d broken.bz2
#   broken.bz2 is not a file bzip2 can unpack
#   $ bzip2 -df broken.bz2
#   no preview: broken.bz2 is not a file from bzip2, and -f may copy it as it is
#   $ bzip2 -f c.log.bz2
#   c.log.bz2 already ends in .bz2, so bzip2 refuses
#   $ bzip2 old
#   old is a folder, so bzip2 skips it
#   $ bzip2 link
#   link is a link, and bzip2 skips those without -f
#   $ bzip2 -f link
#   deletes 1 file (5 B): link
#   creates 1 file: link.bz2
#   the new file holds what was in the old one
#   $ bzip2 hard
#   hard has a second name, and bzip2 skips such files without -f
#   $ bzip2 secret nofile
#   you may not read secret
#   nofile does not exist
#   $ bzip2 -- "my file"
#   deletes 1 file (2 B): my file
#   creates 1 file: my file.bz2
#   the new file holds what was in the old one
#   $ bzip2 -c a.log > new
#   creates 1 file: new
#   $ bzip2 -t c.log.bz2
#   $ bzip2 -ct c.log.bz2
#   bzip2 stops with an error: -c and -t do not go together
#   $ bzip2 --outfile a.log
#   bzip2 stops with an error: it does not know --outfile

_owl_bunzip2() { local un_=1; _owl_bzip2 "$@"; }
_owl_bzip2() {
  _owl_load gzip && _owl_installed || return
  local w tells= job=z only= force= keep= recurse= plain= un= all out T e i p k file sound names=()
  local o= look=() order=() deep=() keys=(); local -A now=() had=() hard=() path=()
  [[ $un_ ]] && job=d
  for w in BZIP2 BZIP; do _owl_environment "$w" || return; [[ ${reply[0]} ]] && { why="bzip2 also takes options from $w here"; return; }; done
  _owl_pack_all "$@" || return; all=("${reply[@]}")
  for w in "${all[@]}"; do                                                  # a name can come before an option, and every -- is skipped
    if [[ $w == -- ]]; then plain=1; elif [[ $w != -* || $plain ]]; then names+=("$w"); fi
  done
  for w in "${all[@]}"; do                                                  # letters first, then the long options
    [[ $w == -- ]] && break; [[ $w == -[!-]* ]] || continue
    for (( i = 1; i < ${#w}; i++ )); do
      case ${w:i:1} in
        c) only=c ;; [zdt]) job=${w:i:1} ;; f) force=1 ;; k) keep=1 ;; [sqv1-9]) ;; h) return ;; [VL]) tells=1 ;;
        *) [[ $tells ]] && break 2; _owl_fails "$cmd stops with an error: it does not know $w"; return ;;
      esac
    done
  done
  for w in "${all[@]}"; do
    case $w in
      --) break ;; --stdout) only=c ;; --decompress) job=d ;; --compress) job=z ;; --test) job=t ;; --force) force=1 ;; --keep) keep=1 ;;
      --small | --quiet | --exponential | --repetitive-best | --repetitive-fast | --fast | --best | --verbose) ;; --help) return ;; --version | --license) tells=1 ;;
      --*) [[ $tells ]] && break; _owl_fails "$cmd stops with an error: it does not know $w"; return ;;
    esac
  done
  [[ $tells ]] && { last=maybe; (( ${#names[@]} )) && why="with -V or -L, the bzip2 of Fedora goes on with the files and others stop"; return; }
  args=("${names[@]}"); [[ $job == z ]] || un=1
  [[ $job == t && $only ]] && { _owl_fails "$cmd stops with an error: -c and -t do not go together"; return; }
  if (( ! ${#args[@]} )); then args=(-) only=${only:-c}; else for w in "${args[@]}"; do [[ $w == - ]] && { why="a file with the name - is not covered yet"; return; }; done; fi
  [[ $job == t ]] && only=t
  if [[ $only ]]; then _owl_pack_reads bzip2; return; fi
  _owl_pack_start || return
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} e=
    _owl_pack_is "$p" "$k"
    for w in .bz2 .bz .tbz2 .tbz; do [[ $p == *"$w" ]] && { e=$w; break; }; done
    [[ ${p##*/} == "$e" && $un ]] && { why="a name such as $p is not covered yet"; return; }
    [[ $T == o && $force ]] && { why="$p is not a regular file"; return; }
    _owl_pack_source "$force" || { [[ $why ]] && return; continue; }
    if [[ ! $un ]]; then
      [[ $e ]] && { _owl_fails "$p already ends in $e, so $cmd refuses"; continue; }
      out=$p.bz2
    elif [[ $e ]]; then out=${p%"$e"}; [[ $e == .t* ]] && out+=.tar
    else out=$p.out; note+=("$p does not end in .bz2, so $cmd adds .out to the name"); fi
    _owl_pack_is "$out" "${k%/*}/${out##*/}"
    if [[ $T && ! $force ]]; then _owl_fails "$out exists, so $cmd leaves it alone"; continue
    elif [[ $T == d ]]; then why="$out is a folder, and $cmd deletes it if it is empty"; return
    elif [[ $T == l && ! -e $out ]] && _owl_hidden "$(realpath -m -- "$out")"; then return
    elif [[ $T && $T != new ]] && ! { [[ $T != l || -e $out ]] && _owl_may r "$out"; }; then _owl_fails "$cmd cannot replace $out"; continue; fi
    [[ ! $force && ${hard[$p]} ]] && { _owl_fails "$p has a second name, and $cmd skips such files without -f"; continue; }
    _owl_pack_put || return
  done
  _owl_pack_end bzip2 -t
}
END_OF_THIS_PART
cat > "$1/chgrp.bash" <<'END_OF_THIS_PART' || return
# chgrp: gives files another group
# kind: 1
# options: -R, -c, -v, -f, -h, -H, -L, -P, --recursive, --changes, --verbose, --silent, --quiet, --dereference, --no-dereference,
#     --preserve-root, --no-preserve-root, --reference=b.log
# declined: -R -L -h
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; echo 1 > old/c.log; ln -s ../b.log old/link.log; ln -s a.log link; ln -s nowhere lost; echo x > 'my file'; chmod 0 closed
# examples:
#   $ chgrp 1 link
#   you are not in that group, so chgrp will refuse
#   $ sudo chgrp 1 a.log
#   changes the group of 1 file (10 B): a.log
#   $ sudo chgrp 1 a.log b.log ./a.log
#   changes the group of 2 files (21 B): a.log  b.log
#   $ sudo chgrp 1 link
#   changes the group of 1 file (10 B): a.log
#   $ sudo chgrp -h 1 link
#   changes the group of 1 file (5 B): link
#   $ sudo chgrp -R 1 old
#   changes the group of 2 files and 1 folder (10 B): old  old/link.log  old/c.log
#   $ sudo chgrp -R -H 1 old
#   no preview: old/link.log is a link, and -H changes the file behind it
#   $ chgrp "" a.log
#   $ chgrp 1x a.log
#   there is no group 1x
#   $ chgrp --reference=b.log a.log
#   $ chgrp 1 nofile
#   nofile does not exist
#   $ chgrp 1 *.txt
#   nothing matches *.txt
#   $ chgrp 1 lost
#   lost is a broken link, so chgrp cannot change it
#   $ sudo chgrp 1 "my file"
#   changes the group of 1 file (2 B): my file
#   $ chgrp 1 closed/x
#   no preview: you may not look inside closed
#   $ chgrp 1 /etc/passwd
#   /etc/passwd belongs to someone else, so chgrp will refuse it

_owl_chgrp() { _owl_load chown && { local group=1; _owl_change_owner "$@"; }; }
END_OF_THIS_PART
cat > "$1/chmod.bash" <<'END_OF_THIS_PART' || return
# chmod: changes who may read, write and run files
# kind: 1
# options: -R, -c, -v, -f, --recursive, --changes, --verbose, --silent, --quiet, --reference=b.log, --preserve-root, --no-preserve-root,
#     --rec, -h, -H, -L, -P, --dereference, --no-dereference
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; echo 1 > old/c.log; ln -s ../a.log old/link.log; ln -s nowhere lost; echo x > 'my file'; echo y > ./-odd; chmod 644 *.log old/c.log my* ./-odd; chmod 755 old; chmod 0 closed
# examples:
#   $ chmod 600 a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod 644 a.log
#   $ chmod +x a.log b.log
#   changes permissions on 2 files (21 B): a.log  b.log
#   $ chmod u=rw,go= a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod g=u old/link.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod 777 a.log
#   777 lets every user on this machine change them
#   changes permissions on 1 file (10 B): a.log
#   $ chmod -R 700 old
#   changes permissions on 1 file and 1 folder (2 B): old  old/c.log
#   $ chmod 600 old old/c.log
#   changes permissions on 1 folder: old
#   old is closed by then, so chmod cannot reach old/c.log
#   $ chmod -R a-x old
#   changes permissions on 1 folder: old
#   this closes old to you too, so chmod cannot go inside
#   $ chmod 600 a.log ./a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod --reference=old a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod a.log 600
#   a.log is not a mode, so chmod will refuse
#   $ chmod 644 nofile
#   nofile does not exist
#   $ chmod 600 *.txt
#   nothing matches *.txt
#   $ chmod 600 lost
#   lost is a broken link, so chmod cannot change it
#   $ chmod 600 "my file"
#   changes permissions on 1 file (2 B): my file
#   $ chmod -- 600 -odd
#   changes permissions on 1 file (2 B): -odd
#   $ chmod 600 closed/x
#   no preview: you may not look inside closed
#   $ chmod -x a.log -R old
#   changes permissions on 1 folder: old
#   this closes old to you too, so chmod cannot go inside
#   $ chmod 600 /etc/passwd
#   /etc/passwd belongs to someone else, so chmod will refuse it

# What these commands share with chown, chgrp, mkdir, mkfifo and mknod is here too.

# Reads a mode such as 644 or u+x,go= into mc, five numbers for each step: what to do, who, which bits, the bits it names, and how to
# take them. This is how chmod itself works (modechange.c in gnulib). Fails when it is not a mode.
_owl_mode() {
  local m=$1 who op bits v named how; mc=()
  if [[ $m =~ ^[0-7]+$ ]]; then
    (( ${#m} < 20 && 8#$m <= 07777 )) || return
    named=07777; (( ${#m} < 5 )) && named=$(( 8#$m & 06000 | 01777 ))      # 755 leaves the setuid and setgid bits of a folder alone, 00755 doesn't
    mc=(= 07777 $(( 8#$m )) $named -); return
  fi
  while :; do
    [[ $m =~ ^([ugoa]*)([-+=].*)$ ]] || return
    who=0 m=${BASH_REMATCH[2]}
    case ${BASH_REMATCH[1]} in *a*) who=07777 ;; *)
      [[ ${BASH_REMATCH[1]} == *u* ]] && who=$(( who | 04700 )); [[ ${BASH_REMATCH[1]} == *g* ]] && who=$(( who | 02070 )); [[ ${BASH_REMATCH[1]} == *o* ]] && who=$(( who | 01007 )) ;;
    esac
    while [[ $m =~ ^([-+=])([0-7]+|[ugo]|[rwxXst]*)(.*)$ ]]; do
      op=${BASH_REMATCH[1]} bits=${BASH_REMATCH[2]} m=${BASH_REMATCH[3]} v=0 named= how=-
      case $bits in
        [0-7]*) (( who == 0 && ${#bits} < 20 && 8#$bits <= 07777 )) && [[ $m == '' || $m == ,* ]] || return; who=07777 v=$(( 8#$bits )) named=07777 ;;
        u) v=0700 how=copy ;; g) v=070 how=copy ;; o) v=07 how=copy ;;
        *) [[ $bits == *r* ]] && v=$(( v | 0444 )); [[ $bits == *w* ]] && v=$(( v | 0222 )); [[ $bits == *x* ]] && v=$(( v | 0111 ))
           [[ $bits == *s* ]] && v=$(( v | 06000 )); [[ $bits == *t* ]] && v=$(( v | 01000 )); [[ $bits == *X* ]] && how=X ;;
      esac
      mc+=("$op" $who $(( v )) ${named:-$(( who ? who & v : v ))} $how)
    done
    [[ $m ]] || return 0
    [[ $m == ,* ]] || return; m=${m#,}
  done
}
# _owl_adjust MODE FOLDER UMASK : what mc makes of this mode, into new. FOLDER is 1 for a folder.
_owl_adjust() {
  local i v w omit; new=$1
  for (( i = 0; i < ${#mc[@]}; i += 5 )); do
    w=$(( ${mc[i+1]} )) v=$(( ${mc[i+2]} )) omit=$(( $2 ? 06000 & ~${mc[i+3]} : 0 ))
    case ${mc[i+4]} in
      copy) v=$(( v & new )); v=$(( v | (v & 0444 ? 0444 : 0) | (v & 0222 ? 0222 : 0) | (v & 0111 ? 0111 : 0) )) ;;
      X) (( new & 0111 || $2 )) && v=$(( v | 0111 )) ;;
    esac
    v=$(( v & (w ? w : ~$3) & ~omit ))
    case ${mc[i]} in
      =) new=$(( new & ((w ? 07777 & ~w : 0) | omit) | v )) ;;
      +) new=$(( new | v )) ;;
      -) new=$(( new & ~v )) ;;
    esac
  done
}

# _owl_walk RULE names... : calls RULE for every file chmod or chown would come to, in their order, with its facts: p the name, t the type
# (d, f, l ...), m the mode, u and g the owner and group, s the size, ino a number of its own, top whether it was named on the line, and link
# whether it was reached through a link. With rec it goes into folders, and follow says through which links, as in find: P none, H the named ones, L all.
# RULE sets skip to a folder that is not entered. For a plain file it can leave an answer in like[$m,$u,$g], a what or - for no change, which
# then holds for the next file with the same facts. That keeps folders with thousands of files fast. been has the files seen so.
_owl_walk() {
  local rule=$1 show sig p t m u g s ino top link skip= d a=() real=() k=-1 count=0; local -A like=() been=(); shift
  for p in "$@"; do
    [[ -e $p || -L $p ]] || { _owl_missing "$p"; [[ $why ]] && return; continue; }
    [[ $p == [-\(\),!]* ]] && p=./$p; a+=("$p")
  done
  (( ${#a[@]} )) || return 0
  (( ${#a[@]} > 1 )) || [[ -L ${a[0]} ]] && { _owl_real "${a[@]}" || return; }
  while IFS=$'\t' read -r -d '' d t ino m s u g p; do
    if (( ++count > BASHOWL_LIMIT )); then more=1; [[ $last == fail ]] || last=maybe; break; fi
    top= link=; if [[ $d == 0 ]]; then top=1 skip= ; (( k++ )); elif [[ $skip && $p == "${skip%/}"/* ]]; then continue; fi
    [[ $t != l && ( $top || $follow == L ) && -L $p ]] && link=1
    if [[ $t == f && ! $link && ${like[$m,$u,$g]} && ! ${been[$ino]} ]] && { [[ ${like[$m,$u,$g]} == - ]] || _owl_may w "$p"; }; then
      if [[ ! ${shut[*]} ]]; then
        been[$ino]=1; [[ ${like[$m,$u,$g]} == - ]] || { chg+=("$p") ways+=("${like[$m,$u,$g]}") kind[$p]=f size[$p]=$s; }
        continue
      fi
    fi
    sig=$m,$u,$g m=$(( 8#$m )); $rule; [[ $why ]] && return
  done < <(find -$follow "${a[@]}" ${rec:--maxdepth 0} -printf '%d\t%y\t%D:%i\t%m\t%s\t%U\t%G\t%p\0' 2>/dev/null)
  (( count )) || why="these files could not be looked up"
}
_owl_shows() { # the name to show, into show: for a link that was named, the file it leads to
  show=$p; [[ $top && $link && ${real[k]} ]] && show=${real[k]#"$PWD"/}; kind[$show]=$t size[$show]=$s
}

_owl_chmod_one() {
  local w old new naive key=
  if [[ $top && ${shut[*]} ]]; then                                        # chmod works through its names in order, so an earlier one may have closed this
    w=${real[k]}; while [[ $w == */* ]]; do w=${w%/*}; [[ $w && ${shut[$w]} ]] && { _owl_fails "${shut[$w]} is closed by then, so chmod cannot reach $p"; skip=$p; return; }; done
    [[ $p == */* ]] && { _owl_plain "$p" "${real[k]}" || { _owl_through "$p" && { skip=$p; return; }; }; }
  fi
  if [[ $t == l ]]; then                                                   # Linux has no permissions for a link itself
    if [[ $opts == *h* || $rec && $follow == P ]]; then return
    elif [[ $top || $follow == L ]]; then _owl_fails "$p is a broken link, so chmod cannot change it"
    elif [[ $rec && $opts == *D* ]]; then why="$p is a link, and --dereference with -R is not covered yet"; fi
    return
  fi
  [[ ${been[$ino]} ]] && return                                            # once more, with the same mode: nothing new
  old=${now[$ino]:-$m}; [[ $t == d ]] && key=1
  if [[ $opts == *h* && $link ]]; then [[ $t == d ]] || return; new=$old      # the link stays as it is, and so does what it leads to
  elif ! _owl_holds "$p" "$u"; then [[ $why ]] && return; (( theirs++ )) || their=$p; new=$old
  else
    if [[ ! ${done[$key,$old]} ]]; then
      _owl_adjust $old ${key:-0} 0; naive=$new; _owl_adjust $old ${key:-0} $mask
      w=$new; (( new & ~naive )) && [[ $modeopt ]] && odds[$key,$old]=1
      _owl_adjust $w ${key:-0} $mask; (( new == w )) && same[$key,$old]=1; done[$key,$old]=$w   # is a second time without effect?
    fi
    new=${done[$key,$old]}
    [[ ${odds[$key,$old]} ]] && odd=1
    (( new & 02000 && me )) && ! _owl_member "$g" && new=$(( new & ~02000 ))   # Linux drops this bit when you are not in the file's group
  fi
  if (( new != old )); then
    _owl_stuck && return; [[ ${now[$ino]} && $t == d ]] && (( new & 0100 && ! (old & 0100) )) && { why="$p changes twice here"; return; }
    if [[ ${now[$ino]} || ! ${same[$key,$old]} ]]; then                    # only known at the end
      [[ ${first[$ino]} ]] || { first[$ino]=$m; order+=("$ino"); _owl_shows; path[$ino]=$show; }
    else
      _owl_shows; chg+=("$show") ways+=("$what"); (( new & 2 && ! (new & 01000) )) && open=1
    fi
    now[$ino]=$new
  fi
  (( new & 02000 && g == 65534 )) && _owl_weak && { why="this container may not know the group of $p"; return; }
  if [[ $t == f && ${same[$key,$m]} && ( $me == 0 && $u != 65534 || $u == "$me" ) ]] && (( now[$ino] ? now[$ino] == new : 1 )); then
    been[$ino]=1; [[ $link ]] || (( new & 06000 )) || { like[$sig]=-; (( new != m )) && like[$sig]=$what; }
  fi
  [[ $t == d ]] || return
  w=; if (( ! me )) && ! { (( me == EUID )) && _owl_shuts "$u" "$g"; }; then [[ $rec && ! ( -r $p && -x $p ) ]] && more=1; return; fi
  if [[ $u == "$me" ]]; then
    (( new & 0100 )) || { if [[ $top ]]; then w=${real[k]}; else w=$(realpath -- "$p"); fi; shut[${w:-/}]=$p; w=1; }
    (( new & 0400 )) || w=2
    [[ $rec ]] || return
    if [[ $w ]]; then
      (( me )) || { _owl_known gid "$g"; (( $? != 2 )) || { why="this container may not know the group of $p"; return; }; }
      skip=$p; [[ $w == 1 ]] && _owl_empty "$p" || _owl_fails "$( (( new != old )) && echo "this closes $p to you too, so" || echo "$p is closed to you, so") chmod cannot go inside"
    elif [[ ! -r $p || ! -x $p ]]; then more=1; fi                          # it opens by then, but for now nobody can look inside
  elif [[ $rec ]] && ! _owl_may rx "$p"; then skip=$p; _owl_fails "you may not look inside $p"
  elif [[ $rec && ! ( -r $p && -x $p ) ]]; then more=1; fi
}
_owl_through() { # path : does it lead through a folder that is closed by then, by way of a link or ..?
  local d=$1 f
  while [[ $d == */* ]]; do
    d=${d%/*}; for f in "${!shut[@]}"; do [[ ${d:-/} -ef $f ]] && { _owl_fails "${shut[$f]} is closed by then, so chmod cannot reach $1"; return 0; }; done
  done
  return 1
}
_owl_stuck() { # something you could change, but not written to either: a read-only disk, or a file locked with chattr
  [[ $t != l ]] && (( me == 0 && u != 65534 || u == me && m & 0200 )) && ! _owl_may w "$p" && why="$p cannot be changed: its disk is read-only, or the file is locked"
}
_owl_member() { [[ $groups ]] || _owl_groups; [[ $groups == *" $1 "* ]]; }   # are you in this group?
_owl_can() { # the number of a right, from capabilities(7). Has root got it? 0 yes, 1 only for what belongs to its container, 2 no
  local k v w
  w=CapBnd:; (( me != EUID )) || w=CapEff:                                       # what root could get, and for root at the keyboard what it has
  while read -r k v; do [[ $k == "$w" ]] && break; done 2>/dev/null </proc/self/status
  [[ $k == "$w" ]] && (( ! (16#$v >> $1 & 1) )) && (( ! me )) && return 2
  read -r k v w 2>/dev/null </proc/self/uid_map && [[ "$k $v $w" != '0 0 4294967295' ]] && return 1
  return 0
}
# In a container that an ordinary user started, root is that user, with more rights only over the users the container knows. A file of
# anybody else shows up as number 65534, which can also be the container's own nobody.
_owl_weak() { # has root fewer rights here than elsewhere? confined becomes no, ids (only over those users) or less (it lacks some)
  local k; (( me == 0 || me == 65534 )) || return 1
  if [[ ! $confined ]]; then confined=no; for k in 0 1 3; do _owl_can $k; case $? in 1) confined=ids ;; 2) confined=less; break ;; esac; done; fi
  [[ $confined != no ]]
}
_owl_shuts() { # owner group : can permissions keep root at the keyboard out of such a folder? Not where the container knows both
  _owl_weak || return; _owl_can 1; case $? in 0) return 1 ;; 2) return 0 ;; esac
  ! { _owl_known uid "$1" && _owl_known gid "$2"; }
}
_owl_known() { # uid or gid, number : does this container know it? 0 yes, 1 no, 2 it shows up as nobody, which can mean both
  local a b c
  while read -r a b c; do (( $2 >= a && $2 - a < c )) && { (( $2 == 65534 )) && return 2; return 0; }; done <"/proc/self/$1_map"; return 1
}
_owl_holds() { # path, the number of its owner : may whoever runs this change its permissions and times?
  (( $2 == me && me != 65534 )) && return; _owl_weak || { (( $2 == me || me == 0 )); return; }; (( me )) && return 1
  _owl_known uid "$2"; case $? in 0) return 0 ;; 1) return 1 ;; esac
  (( me != EUID )) || { bashowl holds "$1"; case $? in 0) return 0 ;; 1) return 1 ;; esac; }
  why="this container may not know who owns $1"; return 1
}
_owl_strangers() { # words... : after a rule, where root has fewer rights. Declines what the rule could not know
  [[ $last == fail ]] && (( ${#del[@]} + ${#over[@]} + ${#make[@]} + ${#chg[@]} + ${#moved[@]} + ${#back[@]} == n[0] + n[1] + n[2] + n[3] + n[4] + n[7] )) && return   # refused already
  local p d i shut=() in=("${over[@]:n[1]}" "${chg[@]:n[3]}") is=(-uid 65534 -o -gid 65534); local -A all=()
  if [[ $confined == ids ]] && (( me == EUID && me == 0 )); then           # Linux answers for root at the keyboard, and only a change of owner needs more
    _owl_allowed; [[ ! $why ]] && declare -F "${rule}_allowed" >/dev/null && "${rule}_allowed"; [[ $why ]] && return
    case $cmd in
      rm|rmdir|mkdir|unlink|truncate|chmod|chown|chgrp|touch|tee|dd|find) return ;;
      cp) [[ " $*" != *' -'[!-]*([!\\ ])[adp]* && " $*" != *' --'@(a|p)* ]] && return ;;             # a plain copy is a new file of root's own
      mv) for (( i = n[4]; i < ${#moved[@]}; i += 2 )); do                 # on one disk, the file only gets another name
          d=.; [[ ${moved[i+1]} == */* ]] && d=${moved[i+1]%/*}/; [[ -e $d && $(stat -c %d -- "${moved[i]}") == "$(stat -L -c %d -- "$d")" ]] || break
          done; (( i < ${#moved[@]} )) || return ;;
    esac; in+=("${args[@]}")
  else
    in+=("${args[@]}" "${del[@]:n[0]}" "${make[@]:n[2]}" "${moved[@]:n[4]}" "${back[@]:n[7]}")
    [[ $confined == less ]] && { is=('!' -uid 0); [[ $cmd == @(chown|chgrp) ]] && { why="root has fewer rights than usual in this container"; return; }; }
  fi
  for p in "${in[@]}"; do
    [[ $p ]] || continue; [[ $p == [/.]* ]] || p=./$p
    [[ -e $p || -L $p ]] && all[$p]=1
    d=${p%"${p##*[!/]}"}; while [[ $d == */* ]]; do d=${d%/*}; [[ -d ${d:-/} ]] && shut+=("${d:-/}"); done
  done
  p=; (( ${#all[@]} )) && IFS= read -r -d '' p < <(find -H "${!all[@]}" \( "${is[@]}" \) -print0 -quit 2>/dev/null)
  [[ $p ]] || (( ! ${#shut[@]} )) || IFS= read -r -d '' p < <(find -H "${shut[@]}" -maxdepth 0 \( "${is[@]}" \) -print0 -quit 2>/dev/null)
  [[ $p ]] || return 0; [[ $p == ./[!/]* ]] && p=${p#./}
  if [[ $confined == less ]]; then why="root has fewer rights than usual in this container"; else why="this container may not know who owns $p"; fi
}
_owl_dropped() { # dropped files, the first is drops, lose the setuid or setgid bit
  (( ! dropped )) || warn+=("$drops$( (( dropped > 1 )) && echo " and $(( dropped - 1 )) more") will no longer run with the rights of its owner or group")
}
_owl_others() { # how many files belong to others
  (( theirs )) || return; last=fail
  if (( theirs == 1 )); then note+=("$their belongs to someone else, so $cmd will refuse it"); else note+=("$theirs of these belong to someone else, so $cmd will refuse them"); fi
}

_owl_chmod() {
  needs=checked what='permissions on'
  local w open= mode= modeopt= only= opts words=() mc=() rec= follow=H here=$PWD groups= theirs=0 their= odd= mask order=() ino old
  local -A val=() shut=() now=() done=() same=() odds=() first=() path=()
  _owl_all "$@" || return
  for w in "${reply[@]}"; do                                               # the mode is the first name, or something like -x anywhere
    if [[ ! $only && $w == -?* && $w != -- && $w != *[!-+=,ugoarwxXst0-7]* ]]; then modeopt=1 mode+=${mode:+,}$w
    else [[ $w == -- ]] && only=1; words+=("$w"); fi
  done
  _owl_options RcvfhHLP 'recursive/R changes/c verbose/v silent/f quiet/f dereference/D no-dereference/h preserve-root/p no-preserve-root/n reference/r:' "${words[@]}" || return
  if [[ $opts == *[hHLPD]* ]] && [[ $(LC_ALL=C command chmod --help 2>/dev/null) != *--no-dereference* ]]; then
    _owl_fails "the chmod on this computer is too old for -h, -H, -L, -P and --dereference"; return
  fi
  if [[ $opts == *r* ]]; then
    [[ $modeopt ]] && { _owl_fails "chmod takes a mode or --reference, not both"; return; }
    w=${val[r]}; [[ -e $w ]] || { _owl_missing "$w"; return; }
    mode=$(stat -L -c %a -- "$w"); mc=(= 07777 $(( 8#$mode )) 07777 -)
  else
    [[ $modeopt ]] || { mode=${args[0]}; args=("${args[@]:1}"); }
    [[ $mode || ${#args[@]} -gt 0 ]] || { last=fail; return; }
    _owl_mode "$mode" || { _owl_fails "${mode:-an empty word} is not a mode, so chmod will refuse"; return; }
  fi
  (( ${#args[@]} )) || { last=fail; return; }
  _owl_umask_for || return; w=${opts//[!hD]/}; w=${w: -1}; opts=${opts//[hD]/}$w; w=${opts//[!HLP]/}    # the last one counts
  if [[ $opts == *R* ]]; then
    rec=-noleaf; follow=${w: -1}; follow=${follow:-H}
    [[ $follow == P && $opts == *D* ]] && { _owl_fails "chmod -R --dereference needs -H or -L"; return; }
    w=${opts//[!pn]/}; [[ ${w: -1} == p ]] && for w in "${args[@]}"; do [[ $w -ef / ]] && { why="--preserve-root with / is not covered yet"; return; }; done
  fi
  _owl_enough; _owl_walk _owl_chmod_one "${args[@]}"; [[ $why ]] && return
  _owl_others
  [[ $odd ]] && last=fail                                                   # the umask holds some of it back, and chmod calls that an error
  for ino in "${order[@]}"; do
    (( now[$ino] == first[$ino] )) && continue
    chg+=("${path[$ino]}"); (( now[$ino] & 2 && ! (now[$ino] & 01000) )) && open=1
  done
  [[ $open ]] && warn+=("${mode:-this} lets every user on this machine change them")
}
END_OF_THIS_PART
cat > "$1/chown.bash" <<'END_OF_THIS_PART' || return
# chown: gives files another owner or group
# kind: 1
# options: -R, -c, -v, -f, -h, -H, -L, -P, --recursive, --changes, --verbose, --silent, --quiet, --dereference, --no-dereference,
#     --from=:5, --preserve-root, --no-preserve-root, --reference=b.log
# declined: --from=1 --from=2
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; echo 1 > old/c.log; ln -s ../b.log old/link.log; ln -s a.log link; ln -s nowhere lost; echo x > 'my file'; cp a.log tool; chmod 4755 tool; chmod 0 closed; mkdir own; echo x > own/tool; chmod 2755 own own/tool
# examples:
#   $ chown 1 a.log
#   only root may give files to someone else, so chown will refuse
#   $ sudo chown 1 a.log
#   changes the owner of 1 file (10 B): a.log
#   $ sudo chown 1:1 a.log b.log ./a.log
#   changes the owner and group of 2 files (21 B): a.log  b.log
#   $ sudo chown :1 link
#   changes the group of 1 file (10 B): a.log
#   $ sudo chown -h 1 link
#   changes the owner of 1 file (5 B): link
#   $ sudo chown -R 1 old
#   changes the owner of 2 files and 1 folder (10 B): old  old/link.log  old/c.log
#   $ sudo chown -R -H 1 old
#   no preview: old/link.log is a link, and -H changes the file behind it
#   $ sudo chown -R -L 1 old
#   changes the owner of 2 files and 1 folder (13 B): old  old/link.log  old/c.log
#   $ sudo chown 1 tool
#   tool will no longer run with the rights of its owner or group
#   changes the owner of 1 file (10 B): tool
#   $ chown -R --reference=own own
#   own/tool will no longer run with the rights of its owner or group
#   changes permissions on 1 file (2 B): own/tool
#   $ sudo chown 1. a.log
#   no preview: write 1:, with a : instead of the dot
#   $ sudo chown --from=1 2 a.log
#   $ chown : a.log
#   $ chown 1x a.log
#   there is no user 1x
#   $ chown 1: a.log
#   1: needs a group after the :, so chown will refuse
#   $ chown --reference=b.log a.log
#   $ chown 1 nofile
#   nofile does not exist
#   $ chown 1 *.txt
#   nothing matches *.txt
#   $ chown 1 lost
#   lost is a broken link, so chown cannot change it
#   $ sudo chown 1 "my file"
#   changes the owner of 1 file (2 B): my file
#   $ chown 1 closed/x
#   no preview: you may not look inside closed
#   $ chown 1 /etc/passwd
#   /etc/passwd belongs to someone else, so chown will refuse it

# The number of a user or group, into id, and a user's own group into login. Reads only the files in /etc: asking further could need the network.
_owl_id() { # passwd or group, name or number
  local l _ from=; id= login=
  if [[ $2 != +* ]]; then
    while IFS=: read -r l _ id login _; do [[ $l == "$2" ]] && return; done < "/etc/$1"
    while read -r l from; do [[ $l == "$1:" ]] && break; from=files; done 2>/dev/null </etc/nsswitch.conf
    [[ ${from:-files} =~ ^files[[:space:]]*(#.*)?$ || $2 == [0-9]* ]] || { why="$2 is not in /etc/$1, and bashowl does not ask anywhere else"; return 1; }
  fi
  id= login=
  [[ $2 =~ ^\+?0*([0-9]{1,10})$ ]] && (( BASH_REMATCH[1] < 4294967295 )) && { id=${BASH_REMATCH[1]}; return; }
  _owl_fails "there is no $([[ $1 == group ]] && echo group || echo user) ${2:-with an empty name}"; return 1
}
# OWNER:GROUP, either may be missing : their numbers into uid and gid
_owl_owner() {
  local id login a=${1%%:*} b=; uid= gid=; [[ $1 == *:* ]] && b=${1#*:}
  if [[ $a ]]; then
    if [[ $1 != *:* && $a == ?*.* ]] && ! while IFS=: read -r id login; do [[ $id == "$a" ]] && break; done </etc/passwd; then why="write ${a%%.*}:${a#*.}, with a : instead of the dot"; return 1; fi
    _owl_id passwd "$a" || return; uid=$id
    if [[ $1 == *: ]]; then [[ $login ]] || { _owl_fails "$1 needs a group after the :, so $cmd will refuse"; return 1; }; gid=$login; fi
  fi
  [[ ! $b ]] || { _owl_id group "$b" && gid=$id; }
}

_owl_chown_one() {
  local nu ng drop=
  if [[ $rec && $t == d ]] && ! { [[ -r $p && -x $p ]] && _owl_may rx "$p"; }; then
    if (( ! me )) && ! { (( me == EUID )) && _owl_weak; }; then more=1
    elif _owl_may rx "$p"; then more=1
    else
      skip=$p; if _owl_may r "$p"; then _owl_empty "$p" || _owl_fails "you may not look inside $p"; else _owl_fails "you may not look inside $p"; return; fi
    fi
  fi
  [[ $link && $opts == *h* ]] && { why="$p is a link, and -h with -$follow is not covered yet"; return; }
  [[ ${been[$ino]} ]] && return
  if [[ $t == l && $opts != *h* && ! ( $rec && $follow == P ) ]]; then
    if [[ -e $p ]]; then why="$p is a link, and -H changes the file behind it"; else _owl_fails "$p is a broken link, so $cmd cannot change it"; fi; return
  fi
  [[ $from ]] && { [[ $from_u && $u != "$from_u" || $from_g && $g != "$from_g" ]] && return; }
  been[$ino]=1 nu=${uid:-$u} ng=${gid:-$g}
  [[ $t != [dl] ]] && (( m & 04000 || (m & 02010) == 02010 )) && drop=1     # Linux then takes these bits away, even when the owner stays the same
  if (( g == 65534 && u != 65534 )) && _owl_weak; then why="this container may not know the group of $p"; return; fi
  if (( u != me )) && ! _owl_holds "$p" "$u"; then [[ $why ]] && return; [[ $uid$gid || $drop ]] && { (( theirs++ )) || their=$p; }; return; fi
  if (( me )); then
    [[ $nu == "$u" ]] || { (( gives++ )) || note+=("only root may give files to someone else, so $cmd will refuse"); last=fail; return; }
    [[ $ng == "$g" ]] || _owl_member "$ng" || { (( gives++ )) || note+=("you are not in that group, so $cmd will refuse"); last=fail; return; }
    [[ $t != [dl] && ! $drop ]] && (( m & 02000 )) && ! _owl_member "$g" && { why="$p belongs to a group you are not in"; return; }
  fi
  [[ $nu != "$u" || $ng != "$g" || $drop ]] || { [[ $link || $t != f ]] || like[$sig]=-; return; }   # a folder keeps its setgid bit, a file with the same mode doesn't
  _owl_stuck && return
  _owl_shows; chg+=("$show")
  if [[ $nu == "$u" && $ng == "$g" ]]; then what='permissions on'
  elif [[ $nu == "$u" ]]; then what='the group of'; elif [[ $ng == "$g" ]]; then what='the owner of'; else what='the owner and group of'; fi
  _owl_mark; [[ $link || $drop || $t != f ]] || like[$sig]=$what
  [[ $drop ]] && { (( dropped++ )) || drops=$show; }
}

_owl_change_owner() { # for chown, and for chgrp with group set
  _owl_load chmod || return; needs=checked
  local w opts uid= gid= from= from_u= from_g= rec= follow=P groups= theirs=0 their= gives=0 dropped=0 drops=
  local -A val=()
  _owl_all "$@" && _owl_options cvfhRHLP "recursive/R changes/c verbose/v silent/f quiet/f dereference/D no-dereference/h preserve-root/p no-preserve-root/n reference/r: from/F:" "${reply[@]}" || return
  _owl_twice F && return
  if [[ $group && $opts == *F* && $(LC_ALL=C command chgrp --help 2>/dev/null) != *--from=* ]]; then
    _owl_fails "the chgrp on this computer is too old for --from"; return
  fi
  if [[ $opts == *r* ]]; then
    w=${val[r]}; [[ -e $w ]] || { _owl_missing "$w"; return; }
    [[ $group ]] || uid=$(stat -L -c %u -- "$w"); gid=$(stat -L -c %g -- "$w")
  else
    (( ${#args[@]} > 1 )) || { last=fail; return; }
    if [[ ! $group ]]; then _owl_owner "${args[0]}" || return
    elif [[ ${args[0]} ]]; then local id login; _owl_id group "${args[0]}" || return; gid=$id; fi
    args=("${args[@]:1}")
  fi
  (( ${#args[@]} )) || { last=fail; return; }
  if [[ $opts == *F* ]]; then
    from_u=$uid from_g=$gid; _owl_owner "${val[F]}" || return
    from=1 w=$uid uid=$from_u from_u=$w w=$gid gid=$from_g from_g=$w
  fi
  w=${opts//[!hD]/}; w=${w: -1}; opts=${opts//[hD]/}$w; w=${opts//[!HLP]/}
  if [[ $opts == *R* ]]; then
    rec=-noleaf follow=${w: -1}; follow=${follow:-P}
    [[ $follow == P && $opts == *D* ]] && { _owl_fails "$cmd -R --dereference needs -H or -L"; return; }
    w=${opts//[!pn]/}; [[ ${w: -1} == p ]] && for w in "${args[@]}"; do [[ $w -ef / ]] && { why="--preserve-root with / is not covered yet"; return; }; done
  elif [[ $opts != *h* ]]; then follow=H; fi
  if [[ $uid$gid ]] && _owl_weak && [[ $confined == ids ]]; then           # root can't give files to somebody the container doesn't know
    [[ ! $uid ]] || _owl_known uid "$uid" || (( $? == 2 )) || { _owl_fails "this container has no user with the number $uid, so $cmd will refuse"; last=maybe; return; }
    [[ ! $gid ]] || _owl_known gid "$gid" || (( $? == 2 )) || { _owl_fails "this container has no group with the number $gid, so $cmd will refuse"; last=maybe; return; }
  fi
  _owl_enough; _owl_walk _owl_chown_one "${args[@]}"; [[ $why ]] && return
  _owl_others
  _owl_dropped
}
_owl_chown() { local group=; _owl_change_owner "$@"; }
END_OF_THIS_PART
cat > "$1/cp.bash" <<'END_OF_THIS_PART' || return
# cp: copies files and folders
# kind: 1
# options: -a, -b, -d, -f, -H, -i, -l, -L, -n, -p, -P, -r, -R, -s, -S .bak, -t old, -T, -u, -v, -x, -Z, --archive, --attributes-only, --backup,
#     --backup=numbered, --context, --copy-contents, --debug, --dereference, --force, --interactive, --keep-directory-symlink, --link, --no-clobber, --no-dereference,
#     --no-preserve=mode, --no-target-directory, --one-file-system, --parents, --preserve, --preserve=mode, --recursive, --reflink=auto,
#     --remove-destination, --sparse=never, --strip-trailing-slashes, --suffix=.bak, --symbolic-link, --target-directory=old, --update, --update=none, --verbose
# declined: --reflink, --reflink=always, -n --backup
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub; echo x > old/a.log; echo 1 > 'my file'; ln -s a.log link; ln -s nowhere lost; touch -d 2020-01-01 b.log; echo 7 > tool; chmod 4755 tool
# examples:
#   $ cp a.log tool
#   tool will no longer run with the rights of its owner or group
#   overwrites 1 file (2 B): tool
#   $ cp a.log c.log
#   creates 1 file: c.log
#   $ cp a.log b.log
#   overwrites 1 file (11 B): b.log
#   $ cp a.log b.log old
#   overwrites 1 file (2 B): old/a.log
#   creates 1 file: old/b.log
#   $ cp 'my file' new
#   creates 1 file: new
#   $ cp -b a.log b.log
#   keeps the old b.log as b.log~
#   creates 1 file: b.log
#   $ cp -u b.log a.log
#   a.log is not older, so -u leaves it alone
#   $ cp -u a.log b.log
#   overwrites 1 file (11 B): b.log
#   $ cp -n a.log b.log
#   b.log exists, so -n leaves it alone
#   $ cp -r old new
#   creates 1 file and 2 folders: new  new/a.log  new/sub
#   $ cp old new
#   old is a folder, so cp skips it without -r
#   $ cp -r old/. new
#   creates 1 file and 2 folders: new  new/a.log  new/sub
#   $ cp --parents old/a.log old/sub
#   creates 1 file and 1 folder: old/sub/old  old/sub/old/a.log
#   $ cp -l a.log new
#   creates 1 file: new
#   $ cp -s a.log new
#   creates 1 link: new
#   $ cp -s a.log old/new
#   -s makes links to a relative name only in this folder, so cp will refuse
#   $ cp -P link new
#   creates 1 link: new
#   $ cp b.log link
#   overwrites 1 file (10 B): a.log
#   link is a link, so the file it points to changes
#   $ cp lost new
#   lost is a broken link, so cp cannot copy it
#   $ cp a.log lost
#   lost is a broken link, so cp will not write through it
#   $ cp -r old old/sub
#   no preview: this copies a folder into itself
#   $ cp a.log a.log
#   a.log and a.log are the same file
#   $ cp nofile old
#   nofile does not exist
#   $ cp a.log nofolder/
#   nofolder/ is not a folder, so cp will refuse
#   $ cp --attributes-only a.log b.log
#   b.log keeps its text, because of --attributes-only

_owl_cp() {
  _owl_load mv && _owl_getopt 'a/archive /attributes-only b/backup:: /copy-contents /debug d/ f/force H/ i/interactive l/link L/dereference n/no-clobber
    P/no-dereference p/ /preserve:: /no-preserve: /parents /path rR/recursive /reflink:: /remove-destination /sparse: /strip-trailing-slashes
    s/symbolic-link S:/suffix: t:/target-directory: T/no-target-directory u/update:: v/verbose /keep-directory-symlink x/one-file-system
    Z/context::' "$@" || return
  local lead= compare= copy_contents= mounted= mounts=() keeps= foreign= p; _owl_has '' copy-contents && copy_contents=1
  _owl_has '' context && [[ -e /sys/fs/selinux/enforce && "${flags[*]}" == *--context=* ]] && { why="--context is not covered yet"; return; }
  _owl_place cp
  [[ $keeps && ! $why ]] && (( me )) && for p in "${over[@]:n[1]}"; do      # a file that is written into keeps its owner, and only that one may do the rest
    [[ ! ${swap[$p]} ]] && ! _owl_owns "$p" && _owl_may w "$p" && { foreign=$p; break; }
  done
  [[ $foreign ]] && _owl_fails "$foreign belongs to someone else, so cp can't keep the permissions or dates there"
  [[ ! $why ]] && { (( me )) || { _owl_load chmod && _owl_weak; }; } && ! _owl_has '' attributes-only && ! _owl_keeps_mode && _owl_loses_rights
}
_owl_keeps_mode() { # do the copies get the permissions of the sources?
  local f keep=; for f in "${flags[@]}"; do
    case $f in --archive | -p | --preserve) keep=1 ;; --preserve=*) [[ $f == *[=,]@(m|a)* ]] && keep=1 ;; --no-preserve=*) [[ $f == *[=,]@(m|a)* ]] && keep= ;; esac
  done; [[ $keep ]]
}
END_OF_THIS_PART
cat > "$1/dash.bash" <<'END_OF_THIS_PART' || return
# dash: the same as bash -c, but it knows less than bash. What the two may read in another way gets no preview
# kind: 5
# options: -e, -i, -u, -v, -x
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ dash -c 'rm a.log'
#   deletes 1 file (10 B): a.log
#   $ dash -c 'cd old; rm a.log; touch new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ dash -c "rm -rf $nothing/"
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ dash -c 'rm {a,b}.log'
#   no preview: sh may read this in another way than bash
#   $ dash -c 'x=a.log; rm $x'
#   no preview: an earlier part of this line sets a variable first
#   $ dash -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ dash -c 'aws s3 rm x'
#   bashowl doesn't know aws, so it can't say what this does
#   $ dash -c 'cat a.log' > new
#   creates 1 file: new
#   $ dash -c 'cat a.log'
#   $ dash -ec 'rm a.log; rm b.log'
#   runs this code: rm a.log; rm b.log
#   $ dash old/a.log
#   runs old/a.log, and bashowl can't look inside
#   $ dash
#   opens dash, and what you type in there decides what changes

_owl_dash() { _owl_load bash && _owl_bash "$@"; }
END_OF_THIS_PART
cat > "$1/dd.bash" <<'END_OF_THIS_PART' || return
# dd: copies a file or a disk, block by block
# kind: 1
# options: if=a.log, of=b.log, bs=1, ibs=1, obs=1, cbs=1, count=1, skip=1, iseek=1, iflag=fullblock, status=none, conv=fsync,
#     conv=sync
# declined: seek=1, oseek=1, oflag=append, conv=notrunc, conv=nocreat, conv=excl
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old
# examples:
#   $ dd if=a.log of=b.log
#   overwrites 1 file (11 B): b.log
#   $ dd if=a.log of=c.log
#   creates 1 file: c.log
#   $ dd if=a.log of=a.log
#   no preview: dd would read and write the same file
#   $ dd if=nofile of=b.log
#   nofile does not exist
#   $ dd if=old of=c.log
#   creates 1 file: c.log
#   old is a folder, so dd has nothing to copy
#   $ dd if=a.log of=old
#   old is a folder, so dd will stop
#   $ dd if=a.log of=nofolder/x
#   there is no folder nofolder, so dd will stop
#   $ dd if=a.log of=/dev/null
#   $ dd if=a.log
#   $ dd if=a.log of=b.log conv=notrunc
#   no preview: writing into part of a file is not covered yet

_owl_dd() {
  local w i to= from= part= sync= none=
  for w in "$@"; do _owl_expand "$w" || return
    for w in "${reply[@]}"; do case $w in
      of=*) to=${w#of=} ;; if=*) from=${w#if=} ;; seek=* | oseek=* | oflag=* | conv=*notrunc* | conv=*nocreat* | conv=*excl*) part=1 ;; conv=*sync*) sync=1 ;; count=0) none=1 ;;
    esac; done
  done
  args=(${to:+"$to"} ${from:+"$from"})
  [[ $from && ! -e $from ]] && { _owl_missing "$from"; return; }
  [[ $from ]] && ! _owl_may r "$from" && { _owl_fails "you may not read $from, so dd will stop"; return; }
  [[ $to ]] || { [[ $sync ]] && last=maybe; [[ -d $from && ! $none ]] && last=fail; return 0; }
  if [[ -L $to ]]; then [[ -e $to ]] || { why="$to is a broken link"; return; }; to=$(realpath -- "$to"); to=${to#"$PWD"/}; fi
  if [[ -b $to ]]; then i=($(lsblk -dno SIZE,MODEL -- "$to" 2>/dev/null)); warn+=("writes over the disk $to (${i[*]:-size unknown})")
  elif [[ -c $to || -p $to ]]; then [[ $sync ]] && last=maybe
  elif [[ -d $to ]]; then _owl_fails "$to is a folder, so dd will stop"
  elif [[ $part ]]; then why="writing into part of a file is not covered yet"
  elif [[ -e $to && $from -ef $to ]]; then why="dd would read and write the same file"
  elif [[ -e $to ]]; then over+=("$to")
  elif [[ $to != */* || -d ${to%/*}/ ]]; then make+=("$to")
  elif (( me != EUID )) && _owl_hidden "$to"; then return
  else _owl_fails "there is no folder ${to%/*}, so dd will stop"; fi
  [[ -d $from && ! $none ]] && _owl_fails "$from is a folder, so dd has nothing to copy"
}
END_OF_THIS_PART
cat > "$1/doas.bash" <<'END_OF_THIS_PART' || return
# doas: runs a command as root, or as another user
# kind: 5
# options: -L, -n, -s, -u root, -C /etc/doas.conf
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ doas mkdir /new-folder
#   creates 1 folder: /new-folder
#   $ doas rm a.log
#   deletes 1 file (10 B): a.log
#   $ doas -u nosuchuser rm a.log
#   there is no user nosuchuser
#   $ doas -s
#   opens a shell as root, and what you type in there decides what changes
#   $ doas sh -c 'rm *.log'
#   deletes 2 files (21 B): a.log  b.log
#   $ doas bash -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ doas rm -z a.log
#   rm stops with an error: it does not know -z
#   $ doas nofile
#   bashowl doesn't know nofile, so it can't say what this does
#   $ doas
#   $ doas cat a.log

_owl_doas() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  _owl_lead +C:Lnsu: '' || { _owl_ended; return; }
  [[ $opts == *[CL]* ]] && { ended=unknown rest=(); return 0; }
  [[ $opts == *s* ]] && rest=(); user=${val[u]-root}
  return 0
}
END_OF_THIS_PART
cat > "$1/find.bash" <<'END_OF_THIS_PART' || return
# find: looks for files, deletes them with -delete, and writes lists of them with -fprint
# kind: 1
# options: -delete, -name '*.log', -iname '*.LOG', -path './*', -ipath './*', -wholename './*', -iwholename './*', -regex '.*log', -iregex '.*LOG',
#     -regextype egrep, -type f, -xtype l, -xtype f, -lname x, -ilname x, -size +1k, -perm 644, -user root, -group root, -uid 0, -gid 0, -links 1,
#     -newer a.log, -newermt 2020-01-01, -anewer a.log, -cnewer a.log, -mtime +1, -atime +1, -ctime +1, -mmin +1, -amin +1, -cmin +1, -daystart, -used 1,
#     -inum 1, -samefile a.log, -fstype ext4, -maxdepth 1, -mindepth 1, -depth, -d, -xdev, -mount, -noleaf, -ignore_readdir_race,
#     -noignore_readdir_race, -warn, -nowarn, -follow, -prune, -quit, -empty, -readable, -writable, -executable, -nouser, -nogroup,
#     -print, -print0, -printf x, -ls, -fprint x, -fprint0 x, -fprintf x y, -fls x, -not -name x, ! -name x, -a -name x, -and -name x, -help, --help,
#     -version, --version
# declined: -exec rm {} +, -execdir rm {} +, -ok rm {} \;, -okdir rm {} \;, -files0-from x, -true, -false
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub new/a/b; echo x > old/c.txt
# examples:
#   $ find old -name c.txt -delete
#   deletes 1 file (2 B): old/c.txt
#   $ find . -name a.log -delete
#   deletes 1 file (10 B): a.log
#   $ find old -type d -delete
#   deletes 1 folder: old/sub
#   folders that still hold other files stay
#   $ find old -name sub -delete
#   deletes 1 folder: old/sub
#   $ find new -type d -empty -delete
#   deletes 3 folders: new/a/b  new/a  new
#   $ find . -name nothing -delete
#   $ find nofolder -delete
#   nofolder does not exist
#   $ find . -name a.log
#   $ find . -name '*.log' -fprint found.txt
#   creates 1 file: found.txt
#   $ find old -fls a.log
#   overwrites 1 file (10 B): a.log
#   $ find . -fprint0 nofolder/found.txt
#   there is no folder nofolder, so find stops
#   $ find old -name c.txt -fprint gone.txt -delete
#   deletes 1 file (2 B): old/c.txt
#   creates 1 file: gone.txt
#   $ find . -name '*.log' -fprint gone.txt -delete
#   no preview: find may delete gone.txt, which it writes, too
#   $ find . -name a.log -exec rm {} +
#   no preview: -exec runs a program for each match
#   $ find . -prune -delete
#   find refuses -prune together with -delete
#   $ find . -name b.log -delete -quit
#   deletes 1 file (11 B): b.log
#   $ find -L old -type f -delete
#   deletes 1 file (2 B): old/c.txt
#   $ find . -name a.log b.log -delete
#   find stops with an error: paths must precede expression: 'b.log'
#   $ find . -name b.log -delete -false
#   no preview: -false after -delete is not covered yet

_owl_find() { # looks with the same words, but writes down a name wherever the real one would delete it
  (( $# )) || return
  local w x= y= lead=() run=() try=() roots=() real=() list=() wrote=() dirs=() links=() keys=() mounts=() mounted= busy=() del_it= bad= prune= deep= empty_now= like= through= ends= hard= hard_late= quit= xl= links_matter= mix= only_files= started= late= able= stop= t s p q h n err stay=; local -A left=() is=() dot=()
  for w in "$@"; do
    _owl_expand "$w" || return
    for w in "${reply[@]}"; do
      if [[ $stop ]]; then continue; fi
      if [[ $x ]]; then                                                  # this word belongs to the one before it
        y=$x x=
        case $y in
          -D) [[ $w == help ]] && { last=ok; return; }; continue ;;      # the rest of -D only prints more
          -type) [[ $w == f && ! $del_it ]] && only_files=1 ;;
          -xtype) if [[ $w == l ]]; then xl=1; else links_matter=$y; fi ;;
          -files0-from) bad=$y ;;
          -printf) try+=("$w"); continue ;;
          -fprint | -fprint0 | -fls) wrote+=("$w"); continue ;;
          -fprintf) wrote+=("$w"); x=-printf; continue ;;
        esac
        run+=("$w"); try+=("$w"); continue
      fi
      if [[ ! $started ]]; then
        case $w in
          -P) (( ${#roots[@]} )) || { lead+=("$w"); continue; } ;;
          -H | -L) (( ${#roots[@]} )) || { lead+=("$w"); through=$w; continue; } ;;
          -D) (( ${#roots[@]} )) || { x=$w; continue; } ;;
          -O*) (( ${#roots[@]} )) || { lead+=("$w"); continue; } ;;
          --) (( ${#roots[@]} )) || { started=--; continue; } ;;
        esac
      fi
      [[ $w == -?* || $w == [\(!] ]] && started=1
      [[ $started == 1 ]] || { roots+=("$w"); continue; }
      [[ $del_it ]] && case $w in                                        # find reports an error when it looks at a file that is gone
        -delete | -empty | -ls | -fls | -printf | -fprintf | -links | -*able | -type | -xtype | -*lname | -size | -perm | -user | -group | -[ug]id | -no[gu]* | -newer* | -[acm]newer | -[acm]time | -[acm]min | -used | -inum | -samefile | -fstype | -context) late=1 ;;
      esac
      case $w in
        -exec | -execdir | -ok | -okdir) why="$w runs a program for each match"; return ;;
        -delete) del_it=1; run+=('(' -depth -printf '%y\t%s\t%n\t%p\0' ')'); try+=(-depth -print); continue ;;
        -print | -print0 | -ls) run+=(-printf ''); try+=(-print); continue ;;    # their output would mix with ours
        -printf) x=$w; run+=(-printf ''); try+=(-printf); continue ;;
        -fprint | -fprint0 | -fls) x=$w; run+=(-printf ''); try+=(-print); continue ;;
        -fprintf) x=$w; run+=(-printf ''); try+=(-printf); continue ;;
        -help | --help | -version | --version) stop=1; continue ;;         # prints that as soon as it gets there
        -true | -false) [[ $del_it ]] && bad="$w after" ;;         # find may then skip the deleting altogether
        -readable | -writable | -executable) able=$w ;;                    # for a link, these ask about the file it points to
        -quit) ends=1; [[ $del_it ]] && quit=1 ;; -links) x=$w; if [[ $del_it ]]; then hard_late=1; else hard=1; fi ;; -follow) through=$w ;;
        -prune) prune=1 ;; -depth | -d) deep=1 ;;
        -empty) [[ $del_it ]] || { empty_now=1; run+=('(' -type d -o -empty ')'); try+=("$w"); continue; } ;;
        '!' | -not | -o | -or | ,) mix=1 ;;
        '(' | ')' | -a | -and | -xdev | -mount | -xautofs | -daystart | -noleaf | -warn | -nowarn | -ignore_readdir_race | -noignore_readdir_race | -nouser | -nogroup) ;;
        -name | -iname | -path | -ipath | -wholename | -iwholename | -regex | -iregex | -lname | -ilname | -type | -xtype | -size | -perm | -user | -group | -uid | -gid | -files0-from) x=$w ;;
        -newer* | -[acm]newer | -samefile) x=$w like=$w ;;
        -[acm]time | -[acm]min | -used | -inum | -fstype | -context | -regextype | -maxdepth | -mindepth) x=$w ;;
        -*) bad="$w, which bashowl does not know," ;;
      esac
      run+=("$w"); try+=("$w")
    done
  done
  if [[ $stop ]]; then
    (( ${#wrote[@]} )) && why="an option that ends find together with one that writes a file is not covered yet"; last=ok; return
  fi
  if [[ ! $del_it ]] && (( ! ${#wrote[@]} )); then                        # it only looks
    if [[ $bad == *know, && $(command find --help 2>/dev/null) == *" ${bad%%,*}"* ]]; then why="${bad%%,*} is not covered yet"; return; fi    # else find knows it no more than we do
    last=unknown; for p in "${roots[@]}"; do [[ -e $p || -L $p ]] || last=${ends:+maybe}; [[ $last ]] || last=fail; done; return
  fi
  [[ $bad == *know, ]] && { why="${bad%%,*} is not covered yet"; return; }
  [[ $bad == -files0-from ]] && { why="a list of folders in a file is not covered yet"; return; }
  # is it a mistake? find says so before it looks for the first file, and there it finds none
  [[ $x ]] && err="it needs one more word after $x" || err=$(LANGUAGE=en find "${lead[@]}" /dev/null/x "${try[@]}" 2>&1 >/dev/null </dev/null)
  if [[ $x || $err != *"/dev/null/x"*": "* ]]; then
    (( ${#wrote[@]} )) && { why="find may write files before it finds the mistake in this line"; return; }
    while [[ $err == "find: warning: "*$'\n'* ]]; do err=${err#*$'\n'}; done; err=${err%%$'\n'*}; err=${err#find: }; _owl_fails "find stops with an error: ${err//\`/\'}"; return
  fi
  [[ $del_it && $prune && ! $deep ]] && { (( ${#wrote[@]} )) && why="find refuses -prune together with -delete, but may write files first" || _owl_fails "find refuses -prune together with -delete"; return; }
  if [[ ! $del_it ]]; then
    args=("${wrote[@]}"); _owl_opens "${wrote[@]}" || return
    for p in "${roots[@]}"; do                                             # find has made this file by the time it looks for it
      [[ -e $p || -L $p || $p == */ ]] || { _owl_real "$p" "${wrote[@]}" || return; for q in "${real[@]:1}"; do [[ $q != "$real" ]] || continue 2; done; }
      list+=("$p")
    done
    (( ${#list[@]} || ! ${#roots[@]} )) || return 0; roots=("${list[@]}")
    command timeout --foreground 0.2 find "${lead[@]}" "${roots[@]}" "${run[@]}" &>/dev/null </dev/null; case $? in 0) ;; 124) last=unknown ;; *) last=fail ;; esac
    (( me == EUID )) || [[ $me$last == 0ok ]] || last=maybe; return        # they may not open the same folders as you
  fi

  args=("${roots[@]:-.}")
  [[ $like ]] && (( ${#wrote[@]} )) && bad="$like and a file that find writes, together with"   # that file may be the one it compares with
  [[ $mix && $empty_now ]] && bad='-empty with "or" or "not", together with'; [[ $quit && $empty_now ]] && bad='-empty and -quit together with'; [[ $quit && $late ]] && bad='a test and -quit after'
  [[ $hard_late && $mix$quit ]] && hard=1; [[ $mix && $xl ]] && links_matter=-xtype
  [[ $able && ( $mix || ! $only_files ) ]] && links_matter=$able
  [[ $able ]] && (( me != EUID )) && bad="$able asks about ${login:-root} here, and that with"
  [[ $bad ]] && { why="$bad -delete is not covered yet"; return; }
  for p in "${roots[@]}"; do [[ -e $p || -L $p ]] || _owl_missing "$p"; done; [[ $why ]] && return; [[ $ends && $last == fail ]] && last=maybe    # -quit may come before the missing one
  _owl_real "${args[@]}" || return
  for p in "${!real[@]}"; do for q in "${!real[@]}"; do
    [[ $p != "$q" && "${real[p]%/}/" == "${real[q]%/}"/* ]] && { why="${roots[p]} is also part of ${roots[q]} here"; return; }
  done; done
  if (( ${#wrote[@]} )); then
    roots=("${real[@]}"); _owl_opens "${wrote[@]}" || return; _owl_real "${wrote[@]}" || return
    for p in "${!real[@]}"; do for q in "${roots[@]}"; do
      [[ "${real[p]}/" == "${q%/}"/* ]] && { why="find may delete ${wrote[p]}, which it writes, too"; return; }
    done; done
  fi
  while IFS=$'\t' read -r -d '' t s n p; do
    [[ $p ]] || { more=1 last=fail; (( me == EUID )) || last=maybe; continue; }     # whoever runs it may see more
    (( ${#list[@]} >= BASHOWL_LIMIT )) && { more=1; break; }
    [[ $p == . || ${is[/$p]} ]] && continue; is[/$p]=1
    [[ $hard && ( $t == d || $n != 1 ) ]] && { why="-links counts $p differently once other names of it are gone"; return; }
    [[ $p =~ (^|/)\.\.?/*$ || $p == */ && -L ${p%"${p##*[!/]}"} ]] && { dot[/$p]=1; [[ $empty_now && $t == d ]] || { last=fail stay=${stay:-.}; continue; }; }    # find cannot delete ./ or link/
    list+=("$p"); kind[$p]=$t; size[$p]=$s
    if [[ $t == d ]]; then
      [[ -r $p && -x $p ]] || { why="you may not look inside $p"; return; }
      dirs+=("$p")
    fi
  done < <(find "${lead[@]}" "${args[@]}" "${run[@]}" 2>/dev/null </dev/null || printf 'x\t0\t0\t\0')
  links_matter=${through:-$links_matter}
  if [[ $links_matter ]]; then                                           # does a link lead to something that goes?
    readarray -d '' -t links < <(find "${args[@]}" -type l -print0 2>/dev/null)
    if (( ${#links[@]} )); then
      [[ $through ]] && { why="$links_matter together with -delete is not covered yet where there are links"; return; }
      _owl_real "${links[@]}" || return; is=(); for p in "${real[@]}"; do is[$p]=1; done
      _owl_once "${list[@]}" || return; for p in "${keys[@]}"; do [[ ${is[$p]} ]] && { why="$links_matter may see it when what a link leads to is gone"; return; }; done
      (( ${#links[@]} > 1 )) && for p in "${list[@]}"; do [[ ${kind[$p]} == l ]] && { why="$links_matter may see it when a link is gone"; return; }; done
    fi
  fi
  if (( ${#dirs[@]} )); then                                             # a folder only goes once it is empty
    while IFS= read -r -d '' h; do [[ $h =~ ^\ *([0-9]+)\ (.*)$ ]]; h=${BASH_REMATCH[2]}; left[/${h%"${h##*[!/]}"}]=${BASH_REMATCH[1]}; done < <(printf '%s\0' "${dirs[@]/#-/./-}" | command xargs -0 sh -c 'exec find "$@" -mindepth 1 -maxdepth 1 -printf "%H\0"' x 2>/dev/null | command uniq -zc)
  fi
  (( ${#list[@]} )) && { _owl_load rm && _owl_mounts; mounted=" ${mounts[*]} "; }
  real=("${list[@]}") list=()
  for p in "${real[@]}"; do
    h=$p; [[ $h == -* ]] && h=./$h; h=${h%"${h##*[!/]}"}
    if [[ ${kind[$p]} == d ]]; then
      if (( ${left[/$h]:-0} )); then [[ $empty_now ]] || stay=1; continue; fi
      [[ ${dot[/$p]} ]] && { last=fail; continue; }
    fi
    if [[ $mounted == *"/${h##*/} "* && ${kind[$p]} != l && $mounted == *" $(realpath -- "$p") "* ]]; then busy+=("$p"); continue; fi   # a single file can be attached too
    list+=("$p"); [[ $h == */* ]] && h=${h%/*} && h=/${h%"${h##*[!/]}"} && left[$h]=$(( ${left[$h]:-1} - 1 ))
  done
  [[ $quit && $stay${busy[0]} ]] && { why="-quit after a folder that find cannot delete is not covered yet"; return; }
  [[ $stay == 1 ]] && _owl_fails "folders that still hold other files stay"
  case ${#busy[@]} in 0) ;; 1) _owl_fails "${busy[0]} is where a disk or folder is attached, so it stays" ;; *) _owl_fails "disks or folders are attached at ${busy[0]} and ${busy[1]}, so these stay" ;; esac
  (( me == EUID || me == 0 )) || late=1                                      # they may not open the same folders as you
  del+=("${list[@]}"); [[ $late && $last != fail ]] && last=maybe
}
END_OF_THIS_PART
cat > "$1/git.bash" <<'END_OF_THIS_PART' || return
# git: previewed for the commands that lose work: clean, reset --hard, checkout --, restore and branch -D
# kind: 1
# options: clean -f, clean -d, clean -x, clean -X, clean -q, clean -n, clean --force, clean --quiet, clean --dry-run, reset --hard,
#     reset --hard -q, reset --hard --quiet, checkout -- a.txt, checkout ., restore a.txt, restore -W a.txt,
#     restore --worktree a.txt, branch -D old
# declined: clean -i, clean -f -e x, clean -f --exclude=x, restore -S a.txt, restore --staged a.txt, restore -s HEAD a.txt,
#     restore -p a.txt
# folder: git init -q; echo one > a.txt; git add a.txt; git -c user.name=me -c user.email=me commit -qm 1; echo two >> a.txt; echo old > b.txt; git branch old
# examples:
#   $ git clean -f
#   deletes 1 file (4 B): b.txt
#   $ git clean
#   git clean does nothing without -f
#   $ git clean -n
#   $ git reset --hard
#   throws away changes in 1 file (8 B): a.txt
#   $ git reset --hard nowhere
#   nowhere is not a commit here
#   $ git checkout -- a.txt
#   throws away changes in 1 file (8 B): a.txt
#   $ git checkout .
#   throws away changes in 1 file (8 B): a.txt
#   $ git restore a.txt
#   throws away changes in 1 file (8 B): a.txt
#   $ git restore b.txt
#   git does not know all of these names, so it changes nothing
#   $ git branch -D old
#   old is fully merged, nothing is lost
#   $ git branch -D nowhere
#   there is no branch nowhere
#   $ git status
#   $ git log --oneline
#   $ git -C . diff
#   $ git push --force
#   no preview for git push yet
#   $ git reset a.txt
#   no preview for git reset yet
#   $ git checkout old
#   no preview for git checkout yet
#   $ git log --output=b.txt
#   no preview for git log yet

_owl_git() {
  (( $# )) || { last=fail; return; }
  local plain=() unsure=; _owl_plainly "$@" || return; last=unknown
  if [[ $1 != clean ]] && _owl_reads; then return; fi
  local g=(git -c core.fsmonitor=false -c core.pager=cat -c core.quotepath=false) sub=$1 a b p k=(); shift
  (( me == EUID )) || [[ $outside$behind == sudosudo && ! $as && ! $inner ]] || { why="git may refuse a folder that belongs to someone else"; return; }
  last=unknown needs=folder unnamed=1                                # git decides by itself which files it changes
  [[ $sub == @(clean|reset|checkout|restore|branch) ]] || { _owl_git_blind "$@"; return; }
  _owl_words "$@" || return; local -x GIT_OPTIONAL_LOCKS=0 LC_ALL=C      # C: git's messages are translated otherwise
  type -P git >/dev/null || { _owl_fails "git is not installed here"; return; }
  "${g[@]}" rev-parse --git-dir &>/dev/null || { _owl_fails "this is not a git repository"; return; }
  case $sub in
    clean)
      _owl_only fdxXqn '--force|--quiet|--dry-run' 'ei' || return
      _owl_has n dry-run && return
      _owl_has f force || [[ $("${g[@]}" config --type=bool clean.requireForce 2>/dev/null) == false ]] || { _owl_fails "git clean does nothing without -f"; return; }
      for a in "${flags[@]}"; do [[ $a == --* ]] || a=${a//q/}; [[ $a == @(-[fdxX]*|--force) ]] && k+=("$a"); done   # a second -f counts: it takes other repositories too
      while IFS= read -r p; do [[ $p == 'Would remove '* ]] || continue; p=${p#Would remove }
        [[ $p == \"* ]] && p=${p:1:-1} && printf -v p "${p//%/%%}"          # git writes an odd name as "a\"b", and printf reads that the same way
        _owl_under "${p%/}"; del+=("${found[@]}"); done < <("${g[@]}" clean -n "${k[@]}" -- "${args[@]}" 2>/dev/null) ;;
    reset)
      _owl_has '' hard || { _owl_git_blind x; return; }; _owl_only q '--hard|--quiet' || return
      (( ${#args[@]} > 1 )) && return
      [[ " $* " == *' -- '[^\ ]* ]] && { _owl_fails "git reset --hard takes no files"; return; }
      b=${args[0]:-HEAD}; "${g[@]}" rev-parse -q --verify "$b^{commit}" &>/dev/null || { _owl_fails "$b is not a commit here"; return; }
      while IFS=$'\t' read -r _ _ p; do chg+=("$p"); done < <("${g[@]}" diff --no-renames --no-ext-diff --no-textconv --numstat "$b" 2>/dev/null)
      what='throws away changes in'; a=$("${g[@]}" rev-list --count "$b..HEAD" 2>/dev/null)
      (( a )) && warn+=("drops $a commit$( (( a > 1 )) && echo s) from this branch") ;;
    checkout | restore)
      if [[ $sub == checkout ]]; then [[ " $* " == ' -- '* || " $* " == ' . '* ]] || { _owl_git_blind x; return; }; _owl_only '' '' || return
      else _owl_only W '--worktree' 'Ssp' || return; fi
      (( ${#args[@]} )) || return
      "${g[@]}" ls-files --error-unmatch -- "${args[@]}" &>/dev/null || { _owl_fails "git does not know all of these names, so it changes nothing"; return; }
      while IFS=$'\t' read -r _ _ p; do chg+=("$p"); done < <("${g[@]}" diff --relative --no-renames --no-ext-diff --no-textconv --numstat -- "${args[@]}" 2>/dev/null); what='throws away changes in' ;;
    branch)
      _owl_has D '' || { _owl_git_blind x; return; }
      for b in "${args[@]}"; do
        a=$("${g[@]}" rev-list --count "$b" --not --exclude="refs/heads/$b" --all 2>/dev/null) || { _owl_fails "there is no branch $b"; continue; }
        if (( a )); then warn+=("$b has $a commit$( (( a > 1 )) && echo s) that exist nowhere else"); else note+=("$b is fully merged, nothing is lost"); fi
      done ;;
  esac
}
_owl_git_blind() { # words after it : says so, unless the name is still being typed and git doesn't know it, not even as an alias
  [[ ! $# && $OWL_OPEN && $at_end && $'\n'$(git --list-cmds=main,others,alias 2>/dev/null)$'\n' != *$'\n'"$sub"$'\n'* ]] && return
  _owl_blind "no preview for git $sub yet"
}
END_OF_THIS_PART
cat > "$1/gunzip.bash" <<'END_OF_THIS_PART' || return
# gunzip: unpacks files that gzip or compress made, and puts each in the place of the old one
# kind: 1
# options: -a, -c, -d, -f, -h, -k, -l, -L, -n, -N, -q, -r, -S .x, -t, -v, -V, --stdout, --to-stdout, --decompress, --uncompress, --force,
#     --help, --keep, --list, --license, --no-name, --name, --quiet, --silent, --recursive, --suffix=.x, --synchronous, --test, --verbose,
#     --version, --ascii
# declined: -S x
# folder: mkdir -p old logs; for x in a b c d; do echo $x > $x; gzip $x; done; echo new > b; echo 1 > 'my file'; gzip 'my file'; cat a.gz c.gz > two.gz; head -c 9 c.gz > cut.gz; echo 1 > plain; gzip -c plain > logs/x.gz; cp logs/x.gz logs/y.gz; echo 2 > logs/note; cp a.gz secret.gz; chmod 0 secret.gz; echo tar > w.tar; gzip -c w.tar > w.tgz; rm w.tar; echo 5 > hard.gz; ln hard.gz hard2.gz; cp c.gz dir.gz; mkdir dir; echo 1 > was; gzip was; mv was.gz now.gz
# examples:
#   $ gunzip a.gz
#   deletes 1 file (24 B): a.gz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ gunzip a
#   deletes 1 file (24 B): a.gz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ gunzip -k a.gz "my file.gz"
#   creates 2 files: a  my file
#   $ gunzip b.gz
#   deletes 1 file (24 B): b.gz
#   overwrites 1 file (4 B): b
#   b exists, so gunzip asks first
#   the new file holds what was in the old one
#   $ gunzip -f b.gz
#   deletes 1 file (24 B): b.gz
#   overwrites 1 file (4 B): b
#   the new file holds what was in the old one
#   $ yes | gunzip b.gz
#   b exists, so gunzip leaves it alone
#   $ gunzip w.tgz
#   deletes 1 file (30 B): w.tgz
#   creates 1 file: w.tar
#   the new file holds what was in the old one
#   $ gunzip -N now.gz
#   deletes 1 file (26 B): now.gz
#   creates 1 file: was
#   the new file holds what was in the old one
#   $ gunzip cut.gz
#   cut.gz is not a file gunzip can unpack
#   $ gunzip a.gz cut.gz
#   no preview: one of these files is damaged or something else, and gunzip may stop there
#   $ gunzip plain
#   plain does not end in .gz, so gunzip skips it
#   $ gunzip -r logs
#   deletes 2 files (56 B): logs/x.gz  logs/y.gz
#   creates 2 files: logs/x  logs/y
#   each new file holds what was in the old one
#   $ gunzip secret.gz
#   you may not read secret.gz
#   $ sudo gunzip secret.gz
#   no preview: you may not read secret.gz, so I cannot look inside
#   $ gunzip dir.gz
#   no preview: dir is a folder, so gunzip cannot unpack dir.gz
#   $ gunzip hard.gz
#   hard.gz has a second name, and gunzip skips such files without -f
#   $ gunzip nofile
#   nofile does not exist
#   $ gunzip -c a.gz > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ gunzip -t a.gz
#   $ zcat x | gunzip

_owl_gunzip() { local un_=1; _owl_load gzip && _owl_gzip "$@"; }
END_OF_THIS_PART
cat > "$1/gzip.bash" <<'END_OF_THIS_PART' || return
# gzip: compresses files, and puts each new file in the place of the old one
# kind: 1
# options: -a, -c, -d, -f, -h, -k, -l, -L, -n, -N, -q, -r, -S .x, -t, -v, -V, -b 12, -1, -9, --ascii, --stdout, --to-stdout, --decompress,
#     --uncompress, --force, --help, --keep, --list, --license, --no-name, --name, --quiet, --silent, --recursive, --suffix=.x, --synchronous,
#     --test, --verbose, --version, --fast, --best, --bits=12, --rsyncable, --presume-input-tty
# declined: -S x, --suffix=.GZ, --lzw
# folder: mkdir -p old logs/in empty; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo 2 > ./-odd; echo old > c.log; gzip -k c.log; echo new > c.log; ln -s a.log link; echo 3 > logs/x; echo 4 > logs/in/y; gzip -k logs/x; echo 5 > hard; ln hard hard2; echo 6 > stuck; chmod 4755 stuck; echo nothing > broken.gz; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; gzip web.tar; mv web.tar.gz web.tgz
# examples:
#   $ gzip a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.gz
#   the new file holds what was in the old one
#   $ gzip -9v a.log b.log
#   deletes 2 files (21 B): a.log  b.log
#   creates 2 files: a.log.gz  b.log.gz
#   each new file holds what was in the old one
#   $ gzip -k a.log
#   creates 1 file: a.log.gz
#   $ gzip c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (30 B): c.log.gz
#   c.log.gz exists, so gzip asks first
#   the new file holds what was in the old one
#   $ gzip -f c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (30 B): c.log.gz
#   the new file holds what was in the old one
#   $ gzip -d web.tgz
#   deletes 1 file (30 B): web.tgz
#   creates 1 file: web.tar
#   the new file holds what was in the old one
#   $ gzip -r logs
#   deletes 2 files (4 B): logs/x  logs/in/y
#   overwrites 1 file (24 B): logs/x.gz
#   creates 1 file: logs/in/y.gz
#   logs/x.gz exists, so gzip asks first
#   each new file holds what was in the old one
#   $ gzip -d broken.gz
#   broken.gz is not a file gzip can unpack
#   $ gzip c.log.gz
#   c.log.gz already ends in .gz, so gzip leaves it
#   $ gzip old
#   old is a folder, so gzip skips it
#   $ gzip link
#   link is a link, and gzip skips those without -f
#   $ gzip hard
#   hard has a second name, and gzip skips such files without -f
#   $ gzip -f stuck
#   stuck runs with the rights of its owner or group, and gzip skips such files
#   $ gzip secret
#   you may not read secret
#   $ gzip "my file" ./-odd nofile
#   deletes 2 files (4 B): my file  -odd
#   creates 2 files: my file.gz  -odd.gz
#   nofile does not exist
#   each new file holds what was in the old one
#   $ gzip *.txt
#   nothing matches *.txt
#   $ gzip -c a.log > b.log
#   overwrites 1 file (11 B): b.log
#   > empties the file first
#   $ gzip -c a.log > a.log.gz && rm a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.gz
#   each part is judged on your files as they are now
#   $ gzip -t c.log.gz
#   $ gzip -l c.log.gz
#   $ gzip -c a.log | wc -c
#   $ gzip -y a.log
#   gzip stops with an error: it does not know -y

_owl_gunzip() { un_=1 _owl_gzip "$@"; }
_owl_gzip() {
  local w un=$un_ force= keep= only= names= recurse= quiet= suffix=.gz e i p k d T out sound asked= say
  local look=() order=() deep=() keys=() o=; local -A now=() had=() hard=() path=()
  _owl_installed && _owl_getopt 'a/ascii c/stdout /to-stdout d/decompress /uncompress f/force hH?/ k/keep l/list L/license n/no-name N/name q/quiet /silent r/recursive
    S:/suffix: /synchronous t/test v/verbose V/ b:/bits: 123456789/fast /best /rsyncable /presume-input-tty /lzw' "$@" || { _owl_pack_order "$@"; return; }
  for w in "${flags[@]}"; do
    case $w in
      --stdout | --to-stdout) only=${only:-c} ;; --list) only=l un=1 ;; --test) only=t un=1 ;;
      --decompress | --uncompress) un=1 ;; --force) force=1 ;; --keep) keep=1 ;; --no-name) names= ;; --name) names=1 ;; --recursive) recurse=1 ;; --quiet | --silent) quiet=1 ;;
      --suffix=*) suffix=${w#*=}
        [[ $suffix =~ ^\.[a-z0-9]{1,20}$ && ! ( .taz.tgz == *"${suffix#.}" && $suffix != @(.z|.gz) ) ]] || { why="a suffix such as ${suffix:-nothing} is not covered yet"; return; } ;;
      --bits=*) [[ ${w#*=} =~ ^[0-9]+$ ]] || { _owl_fails "$cmd stops with an error: -b needs a number"; return; } ;;
      --lzw) why="--lzw is not covered yet"; return ;;
      --license | -[hH?V]) args=(); return ;;                               # it prints that and stops
    esac
  done
  (( ${#args[@]} )) || args=(-)
  if [[ $only ]]; then _owl_pack_reads gzip; return; fi
  _owl_pack_start || return
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} d=${deep[i]} say=
    _owl_pack_is "$p" "$k"
    if [[ ! $T && $un ]] && ! _owl_gzip_ends "$p"; then                     # gunzip a.log finds a.log.gz
      for e in "$suffix" .gz .z -z .Z; do _owl_pack_is "$p$e" "$k$e"; [[ $T ]] && { p+=$e k+=$e; break; }; done
      [[ $T == d && $recurse ]] && { why="$p is a folder, and $cmd may go into it"; return; }
      [[ $T == f && $(stat -c %h -- "$p" 2>/dev/null) != 1 ]] && hard[$p]=1
    fi
    [[ $T == new && ! $un && ! $force ]] && _owl_gzip_ends "$p" && continue
    _owl_pack_source "$force" "$recurse" || { [[ $why ]] && return; continue; }
    if [[ -u $p || -g $p ]]; then _owl_fails "$p runs with the rights of its owner or group, and $cmd skips such files"; continue; fi
    [[ ! $force ]] && { _owl_pack_plain "with -f" || continue; }
    _owl_gzip_ends "$p"
    if [[ $un ]]; then
      if [[ ! $e ]]; then
        if [[ $quiet ]]; then last=maybe; elif [[ ! $recurse || " ${flags[*]} " == *" --verbose "* ]]; then _owl_fails "$p does not end in $suffix, so $cmd skips it"; fi; continue
      fi
      out=${p:0:${#p}-${#e}}; [[ ${e,,} == .t[ag]z ]] && out+=.tar
      if [[ $names ]]; then
        w=$(LC_ALL=C command gzip -lN -- "$p" 2>/dev/null); w=${w#*$'\n'}
        [[ $w =~ ^\ *-?[0-9]+\ +-?[0-9]+\ +-?[0-9.]+%\ ([^$'\n']+)$ ]] || { why="the name inside $p could not be read"; return; }
        w=${BASH_REMATCH[1]}; out=${w##*/}; [[ $p == */* ]] && out=${p%/*}/$out
      fi
    elif [[ $e && ! $force ]]; then [[ $recurse ]] || note+=("$p already ends in $e, so $cmd leaves it"); continue
    else out=$p$suffix; fi
    _owl_pack_is "$out" "${k%/*}/${out##*/}"
    if [[ $d && $T ]] && { [[ ! $un && $force ]] || [[ $un ]] && _owl_gzip_ends "$out"; }; then why="what happens to $out depends on the order of the files in that folder"; return; fi
    case $T in
      d) [[ $un ]] && { why="$out is a folder, so $cmd cannot unpack $p"; return; }
        [[ $force || $stdin ]] || note+=("$out exists, so $cmd asks first")
        _owl_fails "$out is a folder, so $cmd leaves $p"; continue ;;
      [flo]) [[ $force ]] || { _owl_pack_asks "$out" || continue; } ;;
    esac
    _owl_pack_put || return
  done
  _owl_pack_end gzip -t
}
_owl_gzip_ends() { # name : e becomes the ending gzip knows it by, if any
  local s b=${1##*/}
  for s in "$suffix" .gz .z .taz .tgz -gz -z _z; do [[ ${b,,} == ?*"$s" ]] && { e=${b: -${#s}}; return; }; done; e=; return 1
}

# ---- What gzip, bzip2, xz and zstd have in common ---------------------------------------------------------------------------
# Each goes through its names in order. now[key] says what a name holds by then: nothing when it is gone, new when this command made it.
# In the loop p is the name, k its full path, out the new name, and keep says that the old file stays.

_owl_pack_order() { # words... : one of them is no option. But with -V or -h before it, the tool stops there and all is well
  [[ $last == fail && " $*" == *' -'*[VLhH?]* ]] && why="$cmd may stop at one of these options before it comes to the wrong one"
}
_owl_pack_all() { # words... : all of them go into reply, but not so many that looking at each takes too long
  _owl_all "$@" || return; (( ${#reply[@]} <= 1500 )) || { why="more than 1500 names are too many to check one by one"; return 1; }
}
_owl_installed() { looks=.; type -P "$cmd" >/dev/null || { _owl_fails "$cmd is not installed here"; return 1; }; }
_owl_pack_start() { # looks up the names in args, in one go, and with recurse what is in the folders among them
  local p q i r=() f=() a=() b=()
  for p in "${args[@]}"; do [[ $p == - ]] && { (( ${#args[@]} > 1 )) && why="- among other names is not covered yet"; args=(); _owl_pack_input; return 1; }; done
  _owl_once "${args[@]}" || return
  if [[ $recurse ]]; then
    [[ $force ]] && (( ${#args[@]} > 1 )) && { _owl_pack_apart || return; }
    for i in "${!args[@]}"; do
      p=${args[i]}
      if [[ -d $p && ( ! -L $p || $force ) && ${#a[@]} -lt 500 ]]; then
        [[ $p == */ ]] || p+=/; _owl_under "$p"; [[ $p == -* ]] && p=./$p
        for q in "${found[@]:1:500}"; do
          [[ ${kind[$q]} == d ]] && continue
          [[ ${kind[$q]} == l && $force ]] && { why="the link $q in a folder is not covered yet with -f"; return 1; }
          a+=("$q") b+=("${keys[i]}/${q#"$p"}"); deep[${#a[@]}-1]=1
        done
        (( ${#found[@]} > 501 )) && more=1 last=maybe
      else a+=("$p") b+=("${keys[i]}"); fi
    done
    args=("${a[@]}") keys=("${b[@]}")
  fi
  for p in "${args[@]}"; do [[ -f $p && ! -L $p ]] && f+=("$p"); done
  (( ${#f[@]} )) || return 0
  readarray -t r < <(stat -c %h -- "${f[@]}" 2>/dev/null)
  (( ${#r[@]} == ${#f[@]} )) || { why="these files could not be looked up"; return 1; }
  for i in "${!r[@]}"; do [[ ${r[i]} == 1 ]] || hard[${f[i]}]=1; done
}
_owl_pack_apart() { # with -r and -f it also goes through links to folders, so two names can lead to the same files
  local p i k; for i in "${!args[@]}"; do
    p=${args[i]}; [[ -L ${p%"${p##*[!/]}"} && -d $p ]] || continue; p=$(realpath -- "$p")
    for k in "${!args[@]}"; do
      [[ $i == "$k" || $p/ != "${keys[k]}"/* && ${keys[k]}/ != "$p"/* && ! ${args[k]} -ef $p ]] || { why="${args[i]} and ${args[k]} lead to the same files"; return 1; }
    done
  done
}
_owl_pack_screen() { # does its output go to the screen?
  local i; [[ $sep == '|'* && $sep != '||' ]] && return 1
  for (( i = 0; i < ${#redir[@]}; i += 2 )); do [[ ${redir[i]} == '>'* ]] && return 1; done; return 0
}
_owl_pack_input() { if [[ $un ]] || _owl_pack_screen; then last=maybe; else last=unknown; fi; } # what comes in may be damaged, and the screen gets nothing packed
_owl_pack_is() { # name key : T says what is there by then: f, d, l, o for anything else, new, or nothing
  if [[ ${now[$2]+x} ]]; then T=${now[$2]}; elif [[ -L $1 ]]; then T=l; elif [[ -d $1 ]]; then T=d; elif [[ -f $1 ]]; then T=f; elif [[ -e $1 ]]; then T=o; else T=; fi
}
_owl_pack_source() { # goes-through-links quiet-about-links : can it read p, a regular file? Otherwise it goes on with the next name
  local q=$p
  [[ ${deep[i]} && ${now[$k]+x} ]] && { why="$p is named twice, by itself and with its folder"; return 1; }
  case $T in
    '') _owl_missing "$p"; return 1 ;;
    new) why="$p is made by this same command"; return 1 ;;
    l) if [[ ! $1 ]]; then _owl_fails "$p is a link, and $cmd skips those without -f"; return 1; fi
      [[ -e $p ]] || { if [[ $un ]]; then why="$p is a broken link"; else _owl_fails "$p is a broken link"; fi; return 1; }
      q=$(realpath -- "$p"); [[ ${now[$q]+x} ]] && { why="$p leads to a file this same command changes"; return 1; } ;;
  esac
  if [[ -d $q ]]; then _owl_fails "$p is a folder, so $cmd skips it"; return 1
  elif [[ ! -f $q ]]; then _owl_fails "$p is not a regular file, so $cmd skips it"; return 1
  fi
  _owl_read "$p"; case $? in 1) _owl_fails "you may not read $p"; return 1 ;; 2) [[ ! $un ]] || { why="you may not read $p, so I cannot look inside"; return 1; } ;; esac
  file=$q
}
_owl_pack_plain() { # what-else : most skip a file with a second name, and one with the sticky bit
  if [[ -k $p ]]; then _owl_fails "$p has the sticky bit, and $cmd skips such files without -f"; return 1
  elif [[ ${hard[$p]} ]]; then _owl_fails "$p has a second name, and $cmd skips such files without -f"; return 1; fi
}
_owl_pack_asks() { # name : it is there already. Only someone at the keyboard can say yes
  if [[ $stdin ]]; then _owl_fails "$1 exists, so $cmd leaves it alone"; return 1; fi
  note+=("$1 exists, so $cmd asks first"); last=maybe
}
_owl_pack_put() { # p becomes out. o is its full path, unless it stays in the same folder
  local o=${o:-${k%/*}/${out##*/}}
  [[ ${now[$o]} ]] && { why="$cmd would write $out twice"; return 1; }
  [[ $o == "$k" ]] && { why="$out is the name it has already"; return 1; }
  (( ${#out} > 200 )) && { why="a name as long as $out is not covered yet"; return 1; }
  if [[ ! ${now[$o]+x} ]]; then order+=("$o") path[$o]=$out; [[ $T ]] && had[$o]=1; fi
  now[$o]=new; [[ $un ]] && look+=("$file")
  [[ $keep ]] && return
  order+=("$k") path[$k]=$p had[$k]=1 now[$k]=
}
_owl_pack_end() { # tool options... : what has changed in the end? The tool itself says first whether the files it unpacks are whole
  local q n=${#del[@]} named=${#args[@]}; sound=ok args+=("${look[@]}")                       # gunzip a reads a.gz
  if (( ${#look[@]} )); then
    _owl_pack_whole "$@" -- "${look[@]/#-/./-}"
    case $?$1 in 0*) ;; 2gzip) why="gzip warns about $p, so this is not sure"; return ;; 137* | 124*) note+=("only right if ${look[1]+none of these files}${look[1]-"$p"} is ${look[1]-not }damaged: that takes too long to check") ;; *) sound=bad ;; esac
    if [[ $sound == bad ]]; then
      [[ $1 == bzip2 && $force ]] && { why="${look[1]-"$p"}${look[1]+one of these files} is not a file from bzip2, and -f may copy it as it is"; return; }
      (( named > 1 )) && { why="one of these files is damaged or something else, and $cmd may stop there"; return; }
      (( ${#had[@]} > ${#look[@]} )) || [[ $keep && ${#had[@]} != 0 ]] && { why="$p is damaged or something else, and $cmd may delete $out all the same"; return; }
      _owl_fails "$p is not a file $cmd can unpack"; return
    fi
  fi
  for q in "${order[@]}"; do
    if [[ ${now[$q]} ]]; then if [[ ${had[$q]} ]]; then over+=("${path[$q]}"); swap[${path[$q]}]=1; else make+=("${path[$q]}"); fi
    elif [[ ${had[$q]} ]]; then del+=("${path[$q]}"); fi
  done
  (( more && ${#order[@]} + ${#note[@]} == 0 )) && { why="bashowl can't look at all of these files, and $cmd has nothing to do with the ones it sees"; return; }
  needs=folder args+=("${path[@]}")
  if (( ${#del[@]} - n > 1 )); then note+=("each new file holds what was in the old one"); elif (( ${#del[@]} > n )); then note+=("the new file holds what was in the old one"); fi
}
_owl_pack_reads() { # tool options... : it only writes to the screen or a pipe. Whether that goes well matters when more comes after it
  local p q e a=("${args[@]}") i; last=unknown
  if [[ $only == c && ! $un && $1 != zstd && ( $1 != gzip || ${a[0]} == - && ! $force ) ]] && _owl_pack_screen; then
    _owl_fails "$cmd does not write what it compresses to the screen; it needs a > and a name"; return
  fi
  for i in "${!a[@]}"; do
    p=${a[i]}
    if [[ $un && $1 == gzip && $p != - && ! -e $p && ! -L $p ]] && ! _owl_gzip_ends "$p"; then for e in "${suffix:-.gz}" .gz .z -z .Z; do [[ -e $p$e ]] && { args+=("$p$e") a[i]=$p$e; break; }; done; fi
  done
  [[ $sep == @('&&'|'||') ]] || return
  (( ${#a[@]} > 500 )) || [[ $1 == gzip && $un && $recurse ]] && { last=maybe; return; }
  for p in "${a[@]}"; do [[ $p == - || $p -ef /dev/stdin ]] && { last=maybe; return; }; done
  for i in "${!a[@]}"; do
    p=${a[i]}
    if [[ $recurse && -d $p || $1 == zstd* && -L $p && ! $force ]]; then last=maybe; return
    elif [[ ! -e $p ]]; then _owl_missing "$p"; return
    elif [[ -d $p ]]; then _owl_fails "$p is a folder, so $cmd skips it"; return
    elif [[ ! -f $p ]] || { [[ ! -r $p ]] && _owl_may r "$p"; }; then last=maybe; return
    elif ! _owl_may r "$p"; then _owl_fails "you may not read $p"; return
    elif [[ $1 == bzip2 && ! $un && $p == *@(.bz2|.bz|.tbz2|.tbz) ]]; then _owl_fails "$p already ends in .${p##*.}, so $cmd refuses"; return; fi
    [[ $only == c && -L $p ]] && a[i]=$(realpath -- "$p")
  done
  last=ok; [[ $un ]] || return
  _owl_pack_whole "$1" "-$([[ $only == l ]] && echo l || echo t)" "${@:2}" -- "${a[@]/#-/./-}"
  case $? in 0) ;; 124 | 137) last=unknown ;; *) if [[ $force || $quiet ]]; then last=maybe; else last=fail; fi ;; esac
}
_owl_pack_whole() { # tool options... names : lets the tool itself read the files it would unpack, for a moment
  GZIP='' BZIP2='' BZIP='' XZ_OPT='' XZ_DEFAULTS='' timeout -s KILL .2 "$@" &>/dev/null </dev/null
}
END_OF_THIS_PART
cat > "$1/install.bash" <<'END_OF_THIS_PART' || return
# install: copies files and sets their permissions, or makes folders
# kind: 1
# options: -b, -c, -C, -d, -D, -m 644, -p, -S .bak, -t old, -T, -v, -Z, --backup, --backup=numbered, --compare, --context, --debug, --directory,
#     --mode=644, --no-target-directory, --preserve-context, --preserve-timestamps, --suffix=.bak, --target-directory=old, --verbose, -o nosuchuser, -g nosuchgroup, --owner=nosuchuser, --group=nosuchgroup
# declined: -s, --strip, -s --strip-program=x, -C -p
# folder: echo 'echo hi' > run.sh; echo 'echo new' > new.sh; mkdir -p old/sub; echo x > old/run.sh; chmod 700 old; ln -s new.sh link; echo 1 > 'my file'; echo 7 > tool2; chmod 4755 tool2; cp run.sh same; chmod 755 same
# examples:
#   $ install run.sh tool2
#   tool2 will no longer run with the rights of its owner or group
#   overwrites 1 file (2 B): tool2
#   $ install run.sh tool
#   creates 1 file: tool
#   $ install -C run.sh same
#   same is like run.sh already, so -C leaves it alone
#   $ install run.sh new.sh
#   overwrites 1 file (9 B): new.sh
#   $ install -m 644 run.sh new.sh old
#   overwrites 1 file (2 B): old/run.sh
#   creates 1 file: old/new.sh
#   $ install -b run.sh old
#   keeps the old old/run.sh as old/run.sh~
#   creates 1 file: old/run.sh
#   $ install 'my file' old
#   creates 1 file: old/my file
#   $ install -D run.sh app/bin/tool
#   creates 1 file and 2 folders: app  app/bin  app/bin/tool
#   $ install -d app/bin app/share
#   creates 3 folders: app  app/bin  app/share
#   $ install -d old
#   changes permissions on 1 folder: old
#   $ install -d new.sh
#   new.sh is not a folder, so install will refuse
#   $ install run.sh link
#   overwrites 1 file (6 B): link
#   $ install old app
#   old is a folder, so install skips it
#   $ install nofile old
#   nofile does not exist
#   $ install run.sh run.sh
#   run.sh and run.sh are the same file
#   $ install run.sh nofolder/tool
#   there is no folder nofolder, so install will refuse
#   $ install -m 9 run.sh tool
#   9 is not a mode, so install will refuse
#   $ install -s run.sh tool
#   no preview: run.sh is not a program, and then -s may delete the copy again

_owl_install() {
  _owl_load mv && _owl_getopt 'b/backup:: c/ C/compare /debug d/directory D/ g:/group: m:/mode: o:/owner: p/preserve-timestamps /preserve-context s/strip
    /strip-program: S:/suffix: t:/target-directory: T/no-target-directory v/verbose Z/context::' "$@" || return
  local lead= compare= copy_contents= folders= cut= f v uid= gid= perm mode=755 group= owner= groups x other= verb=install
  for f in "${flags[@]}"; do
    v=${f#*=}
    case $f in
      --compare) compare=1 ;; --directory) folders=1 ;; -D) lead=1 ;; --strip) cut=1 ;; --mode=*) mode=$v ;; --group=*) group=$v ;; --owner=*) owner=$v ;;
      --strip-program=*) x=$v ;; --debug) _owl_offers "$f" "$f" || return ;;
      --context=*) [[ ! -e /sys/fs/selinux/enforce ]] || { why="--context is not covered yet"; return; } ;;
    esac
  done
  [[ $compare ]] && _owl_has '' preserve-timestamps && { why="-C with -p is an error in some versions of install"; return; }
  [[ $cut && $x ]] && { why="this runs ${x:0:30} on the copy"; return; }
  if [[ $mode =~ ^0*([0-7]{1,4})$ ]]; then mode=${BASH_REMATCH[1]}
  elif [[ $mode =~ ^[ugoa]*([-+=]([rwxXst]*|[ugo]))+(,[ugoa]*([-+=]([rwxXst]*|[ugo]))+)*$ ]]; then mode=
  else _owl_fails "$mode is not a mode, so install will refuse"; return; fi
  if [[ $owner && $owner != *[!0-9]* ]]; then x=$owner; elif [[ $owner ]]; then x=$(id -u -- "$owner" 2>/dev/null) || { _owl_fails "there is no user $owner"; return; }; fi
  [[ $owner ]] && uid=$x; [[ $owner && $x != "$me" ]] && other=$owner
  perm=$mode                                                             # _owl_place has a mode of its own
  if [[ $group && $group != *[!0-9]* ]]; then x=$group; elif [[ $group ]]; then x=$(getent group "$group" 2>/dev/null) || { _owl_fails "there is no group $group"; return; }; x=${x#*:*:} x=${x%%:*}; fi
  [[ $group ]] && gid=$x; _owl_groups; [[ $group && $groups != *" $x "* ]] && other=$group
  if [[ $folders ]]; then
    [[ $cut ]] && { _owl_fails "-d and -s do not go together"; return; }
    _owl_has '' target-directory && { _owl_fails "-d and -t do not go together"; return; }
    _owl_install_folders; return
  fi
  if [[ $cut ]]; then
    local tdir=; _owl_has '' target-directory && tdir=1
    [[ $compare ]] && { _owl_fails "-C and -s do not go together"; return; }
    for f in "${args[@]}"; do
      [[ -f $f && -r $f ]] || continue; x=; IFS= LC_ALL=C read -r -N 4 x < "$f" 2>/dev/null
      [[ $x == $'\x7fELF' || ( $f == "${args[-1]}" && ! $tdir && ${#args[@]} -gt 1 ) ]] || { why="$f is not a program, and then -s may delete the copy again"; return; }
    done
    command -v strip >/dev/null || { why="-s needs strip, which is not installed"; return; }
  fi
  _owl_place install; [[ $why || ! $mode ]] || (( 8#$mode & 06000 )) || _owl_loses_rights
  [[ $other && ! $why ]] && (( me && ${#over[@]} + ${#make[@]} > n[1] + n[2] )) && _owl_fails "only root may give files to $other, so install ends with an error"
}
_owl_install_folders() {
  local p d f x i have want real closes=; local -A built=() shut=()
  _owl_has '' no-target-directory && (( ${#args[@]} > 2 )) && { _owl_fails "install -T takes two names"; return; }
  needs=owner; (( ${#args[@]} )) || { last=fail; return; }
  [[ $other ]] && (( me )) && { why="only root may give folders to $other"; return; }
  (( ! me )) || { if [[ $mode ]]; then (( (8#$mode & 0300) == 0300 )); else [[ ,${flags[*]##*--mode=} =~ ,[ua]+[=+][rsX]*w[rsX]*x ]]; fi || closes=1; }
  for p in "${args[@]}"; do
    d=${p%"${p##*[!/]}"}; d=${d:-${p:0:1}}
    [[ $d ]] || { _owl_missing "$p"; continue; }
    real=$(realpath -m -- "$d")
    if (( ${#shut[@]} )); then                                                                 # does the way there lead through one of them?
      for ((i=1; i<=${#d}; i++)); do
        [[ ${d:i:1} == / || $i == ${#d} ]] || continue
        for x in "${!shut[@]}"; do
          f=$(realpath -m -- "${d:0:i}"); [[ $f == "$x"/* || ( $f == "$x" && $i -lt ${#d} ) ]] && { why="-m closes ${shut[$x]} before $d is reached"; return; }
        done
      done
    fi
    if [[ -d $d ]]; then [[ ${built[$real]} ]] && continue                                     # it gets the permissions anyway
      [[ $mode ]] || { why="${d#./} exists, and what -m changes there is not covered yet"; return; }
      f=$(stat -L -c '%a %u %g' -- "$d"); x=${f#* }; [[ ${uid:-${x% *}} == "${x% *}" && ${gid:-${x#* }} == "${x#* }" ]] && x=
      have=$(( 8#${f%% *} )) want=$(( 8#$mode ))
      if (( (have & 0777) != (want & 0777) || (want & 07000 & ~have) )) || [[ $x ]]; then
        built[$real]=1; [[ $x ]] && what="the owner or permissions of"; what=${what:-permissions on}; [[ -L $d ]] && d=${real#"$PWD"/}                                   # the folder changes, not the link
        chg+=("$d"); fi
    elif [[ -e $d ]]; then _owl_fails "$d is not a folder, so install will refuse"
    else _owl_folders "$d" || { [[ $why ]] && return; continue; }; fi
    if [[ $closes && ( -d $d || ! -e $d ) ]]; then shut[$real]=$d; [[ $PWD/ == "$real"/* ]] && { why="-m closes the folder you are in"; return; }; fi
  done
}
_owl_identical() { # source target : does install -C leave it alone?
  [[ -f $1 && -f $2 && ! -L $2 ]] || return
  local p a; a=$(stat -c '%s %a %u %g' -- "$2")
  [[ ${a%% *} == "$(stat -L -c %s -- "$1")" ]] || return
  [[ $perm ]] || { why="-C with a mode in letters is not covered yet"; return 1; }
  [[ $owner$group ]] && { why="-C with -o or -g is not covered yet"; return 1; }
  [[ $root || $as ]] && { why="-C with ${behind:-sudo} is not covered yet"; return 1; }
  printf -v p %o $(( 8#$perm ))
  [[ ${a#* } == "$p $UID $(id -rg)" && ${#p} -le 3 && $(stat -L -c %a -- "$1") != ???? ]] || return
  [[ -r $1 && -r $2 ]] || return
  command -v cmp >/dev/null || { why="-C needs cmp, to see whether the files differ"; return 1; }
  cmp -s -- "$1" "$2"
}
END_OF_THIS_PART
cat > "$1/kill.bash" <<'END_OF_THIS_PART' || return
# kill: stops programs by their number
# kind: 3
# options: -9, -KILL, -SIGKILL, -s TERM, -n 9, -l, -L
# declined: %1
# folder: true
# examples:
#   $ kill 99999999
#   there is no process 99999999
#   $ kill -9 99999999
#   there is no process 99999999
#   $ kill 99999998 99999999
#   there is no process 99999998
#   there is no process 99999999
#   $ kill %1
#   no preview: %1 is not covered yet
#   $ kill -l
#   $ kill -0 99999999
#   $ kill -s HUP 99999999
#   there is no process 99999999
#   $ kill $(pidof x)
#   no preview: $(pidof x) is only known once it runs
#   $ kill name
#   no preview: name is not covered yet
#   $ kill -n 15 99999999
#   there is no process 99999999

_owl_kill() {
  (( $# )) || { last=fail; return; }
  local w sig=TERM verb p i t=() want=
  for w in "$@"; do
    _owl_expand "$w" || return
    for p in "${reply[@]}"; do
      if [[ $want ]]; then sig=$p; want=
      elif [[ $p == -[sn] ]]; then want=1
      elif [[ $p == -[lL]* ]]; then return
      elif [[ $p == -?* && ${#t[@]} -eq 0 && $sig == TERM ]]; then sig=${p#-}
      elif [[ $p =~ ^[0-9]+$ ]]; then t+=("$p")
      else why="$p is not covered yet"; return; fi
    done
  done
  sig=${sig#SIG}; type -P ps >/dev/null || { why="this needs ps, from the procps package"; return; }
  case $sig in TERM | 15 | KILL | 9 | INT | 2 | QUIT | 3) verb=stops ;; 0) return ;; STOP | 19 | TSTP | 20) verb=pauses ;; CONT | 18) verb=resumes ;; *) verb="sends signal $sig to" ;; esac
  for p in "${t[@]}"; do
    i=($(ps -o etime=,rss=,comm= -p "$p" 2>/dev/null)); (( ${#i[@]} )) || { _owl_fails "there is no process $p"; continue; }
    warn+=("$verb ${i[*]:2} (running ${i[0]}, $(( (i[1] + 512) / 1024 )) MB)")
    if (( me == EUID )); then builtin kill -0 "$p" 2>/dev/null; else (( ! me )) || [[ $(stat -c %u "/proc/$p" 2>/dev/null) == "$me" ]]; fi || note+=("it belongs to another user, so $( [[ $as ]] && echo "$login may not do this" || echo "this needs sudo")")
  done
}
END_OF_THIS_PART
cat > "$1/killall.bash" <<'END_OF_THIS_PART' || return
# killall: stops every program with this name
# kind: 3
# options: -9, -KILL, -15, -TERM
# declined: another-name, -HUP, -e, -i, -I, -o 1h, -q, -r, -s KILL, -u root, -v, -w, -y 1h, -g, --wait
# folder: true
# examples:
#   $ killall no-such-program
#   no process matches no-such-program
#   $ killall -9 no-such-program
#   no process matches no-such-program
#   $ killall -i no-such-program
#   no preview: -i is not covered yet
#   $ killall -u root no-such-program
#   no preview: -u is not covered yet
#   $ killall $(cat name)
#   no preview: $(cat name) is only known once it runs

_owl_killall() { _owl_load pkill && _owl_pkill "$@"; }
END_OF_THIS_PART
cat > "$1/ln.bash" <<'END_OF_THIS_PART' || return
# ln: gives a file a second name, or makes a link to it
# kind: 1
# options: -b, -d, -f, -F, -i, -L, -n, -P, -s, -s -r, -S .bak, -t old, -T, -v, --backup, --backup=numbered, --directory, --force, --interactive, --logical,
#     --no-dereference, --no-target-directory, --physical, --symbolic, -s --relative, --suffix=.bak, --target-directory=old, --verbose
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log; ln -s old link; echo 1 > 'my file'
# examples:
#   $ ln a.log new
#   creates 1 file: new
#   new and a.log are then one file with two names
#   $ ln -s a.log new
#   creates 1 link: new
#   new leads to a.log
#   $ ln -s b.log old/new
#   creates 1 link: old/new
#   old/new leads nowhere: there is no old/b.log
#   $ ln -sr b.log old/new
#   creates 1 link: old/new
#   old/new leads to b.log
#   $ ln -s a.log b.log
#   b.log exists, so ln will refuse without -f
#   $ ln -sf a.log b.log
#   overwrites 1 file (11 B): b.log
#   b.log leads to a.log
#   $ ln -sb a.log b.log
#   keeps the old b.log as b.log~
#   creates 1 link: b.log
#   b.log leads to a.log
#   $ ln -s a.log b.log old
#   creates 1 link: old/b.log
#   old/a.log exists, so ln will refuse without -f
#   old/b.log would lead to itself
#   $ ln -s 'my file' new
#   creates 1 link: new
#   new leads to my file
#   $ ln -s old new
#   creates 1 link: new
#   new leads to old
#   $ ln old new
#   old is a folder, and only files can have a second name. Use ln -s
#   $ ln -sfn nowhere link
#   overwrites 1 file: link
#   link leads nowhere: there is no nowhere
#   $ ln nofile new
#   nofile does not exist
#   $ ln -s a.log nofolder/new
#   there is no folder nofolder, so ln will refuse
#   $ ln -sf a.log a.log
#   a.log and a.log are the same file
#   $ ln a.log -- -odd
#   creates 1 file: -odd
#   -odd and a.log are then one file with two names

_owl_ln() {
  needs=folder
  _owl_load mv && _owl_getopt 'b/backup:: dF/directory f/force i/interactive L/logical n/no-dereference P/physical r/relative s/symbolic S:/suffix:
    t:/target-directory: T/no-target-directory v/verbose' "$@" || return
  local verb=ln f s t d to src dest into= sym= rel= logical= force= inter= same= alone= bak= end= bk asks= k at=0 keys=() real_src=() tdir=() many all=() mounted= mounts=(); local -A highest=() device=() seen=() landed=() goal=()
  for f in "${flags[@]}"; do
    case $f in
      --force) force=1 inter= ;; --interactive) inter=1 force= ;; --logical) logical=1 ;; --physical) logical= ;; --no-dereference) same=1 ;;
      --relative) rel=1 ;; --symbolic) sym=1 ;; --no-target-directory) alone=1 ;;
      --target-directory=*)
        (( ${#tdir[@]} )) && { _owl_fails "only one -t is allowed"; return; }
        tdir=("${f#*=}"); [[ -d $tdir ]] || { _owl_hidden "$tdir" || _owl_fails "${tdir:-an empty name} is not a folder, so ln will refuse"; return; } ;;
    esac
  done
  (( ${#args[@]} )) || { last=fail; return; }
  [[ $rel && ! $sym ]] && { _owl_fails "-r works only together with -s"; return; }
  [[ $alone && ( ${#tdir[@]} -gt 0 || ${#args[@]} -ne 2 ) ]] && { _owl_fails "ln -T takes two names and no -t"; return; }
  _owl_backups || return
  src=("${args[@]}")
  if (( ${#tdir[@]} )); then dest=$tdir into=1
  elif (( ${#args[@]} == 1 )); then dest=. into=1
  else
    dest=${args[-1]}; unset 'src[-1]'
    [[ -d $dest && ! $alone && ! ( $same && -L $dest ) ]] && into=1
  fi
  [[ $into && $same && -L $dest ]] || [[ ! $into && ${#src[@]} -gt 1 ]] && { _owl_hidden "$dest" || _owl_fails "$dest is not a folder, so ln will refuse"; return; }
  if [[ ! $into ]]; then
    [[ $dest == */ || ! $dest ]] && { _owl_hidden "$dest" || _owl_fails "${dest:-an empty name} is not a folder, so ln will refuse"; return; }
    [[ $dest == */* && ! -d ${dest%/*}/ ]] && { _owl_hidden "${dest%/*}" || _owl_fails "there is no folder ${dest%/*}, so ln will refuse"; return; }
  fi
  many=${#src[@]}; (( many > 1 )) && { _owl_once "${src[@]}" "$dest/." || return; real_src=("${keys[@]}"); }
  for s in "${src[@]}"; do
    k=${real_src[at++]} f=${s%"${s##*[!/]}"}; t=$dest; [[ $into ]] && t=${dest%/}/${f##*/}; d=.; [[ $t == */* ]] && d=${t%/*}/
    [[ $s ]] || { _owl_missing "$s"; continue; }
    if [[ $k && ! $sym ]]; then f=$k; while [[ $f == */* ]]; do [[ ${landed[$f]} ]] && { why="$s changes before it gets a second name"; return; }; f=${f%/*}; done; fi
    if [[ ! $sym ]]; then
      if [[ $logical && -L $s && ! -e $s ]]; then _owl_fails "$s is a broken link, so ln -L cannot follow it"; continue; fi
      [[ -e $s || -L $s ]] || { _owl_missing "$s"; continue; }
      [[ -d $s && ( $logical || ! -L $s ) ]] && { [[ $inter && ( -L $t || -e $t && ! -d $t || ${seen[$t]} ) ]] && _owl_has '' directory && asks=1; _owl_fails "$s is a folder, and only files can have a second name. Use ln -s"; continue; }
    fi
    to=$s; [[ $rel ]] && { to=$(realpath -m --relative-to="$(realpath -m -- "$d")" -- "$s") || { why="$s could not be looked up"; return; }; }
    if [[ -e $t || -L $t || ${seen[$t]} ]]; then
      if [[ ! $force$inter$bak ]]; then _owl_fails "$t exists${seen[$t]:+ by then}, so ln will refuse without -f"; continue; fi
      [[ -d $t && ! -L $t ]] && { _owl_fails "$t is a folder, so ln will refuse"; continue; }
      if [[ ${seen[$t]} ]]; then
        [[ $bak || $inter ]] && { why="two links would both become $t"; return; }
        if [[ $sym ]]; then seen[$t]=$to goal[$t]=$to; else _owl_fails "two sources share the name ${t##*/}, so ln will refuse the second"; fi; continue
      fi
      if [[ ! -L $t && $to -ef $t ]] || [[ ! $sym && ! $logical && -L $s && -L $t ]]; then
        _owl_once "$to" "$t" || return
        if (( ${#reply[@]} == 1 )); then
          if [[ $bak ]]; then [[ $sym ]]; else [[ $inter ]]; fi || { _owl_fails "$s and $t are the same file"; continue; }
          [[ ! $sym ]] && { asks=$inter; _owl_may w "$d" || _owl_fails "you may not change what is in $d"; continue; }
        elif [[ $sym && $force && ! $bak && $(stat -L -c %h -- "$to") == 1 ]]; then _owl_fails "$s and $t are the same file"; continue
        elif [[ ! $sym && ( ! -L $s || $logical ) && ! $bak ]]; then note+=("$t is $s already"); asks=$inter; continue
        elif [[ ! $sym && -L $s && ! $logical && "$(stat -c %d:%i -- "$s")" == "$(stat -c %d:%i -- "$t")" ]]; then why="$s and $t are one link with two names"; return; fi
      fi
      [[ $sym ]] || _owl_linkable "$s" "$d" "${logical:-1}" || { [[ $why ]] && return; continue; }
      [[ $inter ]] && asks=1
      if [[ $bak ]]; then _owl_backup "$t" || { [[ $why ]] && return; continue; }; [[ ${seen[$bk]} ]] && { why="$bk is also the name of a backup"; return; }; seen[$bk]=1 make+=("$t"); else over+=("$t"); fi
    else
      [[ $sym ]] || _owl_linkable "$s" "$d" "${logical:-1}" || { [[ $why ]] && return; continue; }
      make+=("$t")
    fi
    [[ $t == "${make[-1]-}" && ( $sym || ( -L $s && ! $logical ) ) ]] && kind[$t]=l
    seen[$t]=$to; [[ $k ]] && landed[${real_src[-1]}/${t##*/}]=1
    if [[ ! $sym ]]; then (( many == 1 )) && note+=("$t and $s are then one file with two names"); continue; fi
    [[ ${goal[$t]} ]] || all+=("$t"); goal[$t]=$to
  done
  (( ! ${#all[@]} )) || _owl_ln_leads || return
  [[ $asks ]] && note+=("it will ask before overwriting")
}
_owl_ln_leads() { # where do the new links in all lead? To nowhere, to themselves, or through each other
  local t d f i=0 k hit at here lost=0 self=(); local -A fresh=() trail=()
  _owl_once "${all[@]}" || return; here=$(builtin pwd -P); for k in "${keys[@]}"; do fresh[$k]=1; done; self=("${keys[@]}")
  for t in "${all[@]}"; do
    k=${self[i++]} f=${goal[$t]} d=; [[ $f != /* && $t == */* ]] && d=${t%/*}/; f=$d$f
    _owl_trail "$f"
    if [[ $hit && $hit != "$k" ]]; then why="one of these links would lead through another"; return 1; fi
    if [[ $hit ]] && (( ${#all[@]} == 1 )); then note+=("${t#./} would lead to itself")
    elif [[ $hit || ! -e $f ]]; then
      (( lost++ )) || if [[ $hit ]]; then note+=("${t#./} leads nowhere: it would lead to itself"); else note+=("${t#./} leads nowhere: there is no ${f#./}"); fi
    elif (( many == 1 )); then if [[ $rel ]]; then note+=("${t#./} leads to $s"); else note+=("${t#./} leads to ${f#./}"); fi; fi
  done
  (( lost > 1 )) && note+=("$(( lost - 1 )) more of these links lead nowhere"); return 0
}
_owl_trail() { # path : is one of the new links on the way there? Its full name goes into hit, and the way's end into at
  local d=${1%/*} rest=$1 p l hops=0; hit=
  if [[ $1 != */* || $1 == */ ]]; then d=
  elif [[ ${trail[$d]} ]]; then at=${trail[$d]} rest=${1##*/}; [[ $at == !* ]] && { hit=${at#!}; return; }
  elif [[ $d ]]; then _owl_trail "$d/"; trail[$d]=${hit:+!}${hit:-${at:-/}}; [[ $hit ]] && return; rest=${1##*/}
  fi
  if [[ ! $d ]]; then at=$here; [[ $1 == /* ]] && at=; fi
  at=${at%/}
  while [[ $rest ]]; do
    p=${rest%%/*}; if [[ $rest == */* ]]; then rest=${rest#*/}; else rest=; fi
    case $p in '' | .) continue ;; ..) at=${at%/*}; continue ;; esac
    p=$at/$p; [[ ${fresh[$p]} ]] && { hit=$p; return; }
    if [[ -L $p ]]; then
      (( ++hops > 40 )) && return; l=$(readlink -- "$p"); rest=$l/$rest; [[ $l == /* ]] && at=
    else at=$p; fi
  done
}
END_OF_THIS_PART
cat > "$1/lzma.bash" <<'END_OF_THIS_PART' || return
# lzma: compresses files the way old versions of xz did, and puts each new file in the place of the old one
# kind: 1
# options: -d, -k, -f, -c, -t, -9, -e, -q, -v, --decompress, --keep, --force, --stdout
# declined: --files, --single-stream
# folder: echo 'GET / 200' > a.log; echo b > b.log; lzma -k b.log
# examples:
#   $ lzma a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.lzma
#   the new file holds what was in the old one
#   $ lzma -f b.log
#   deletes 1 file (2 B): b.log
#   overwrites 1 file (25 B): b.log.lzma
#   the new file holds what was in the old one
#   $ lzma b.log.lzma
#   b.log.lzma already ends in .lzma, so lzma skips it

_owl_lzma() { _owl_load xz && _owl_lzma "$@"; }
END_OF_THIS_PART
cat > "$1/mkdir.bash" <<'END_OF_THIS_PART' || return
# mkdir: makes folders
# kind: 1
# options: -p, -v, -Z, -m 700, --parents, --verbose, --mode=700, --context
# declined: --context=some
# folder: echo 'GET / 200' > a.log; mkdir old closed; ln -s nowhere lost; ln -s old link; chmod 0 closed
# examples:
#   $ mkdir new
#   creates 1 folder: new
#   $ mkdir new/sub
#   there is no folder new
#   $ mkdir -p new/sub/deep
#   creates 3 folders: new  new/sub  new/sub/deep
#   $ mkdir new new/sub
#   creates 2 folders: new  new/sub
#   $ mkdir -p old/new new old
#   creates 2 folders: old/new  new
#   $ mkdir old new
#   creates 1 folder: new
#   old exists already
#   $ mkdir -p a.log/x
#   a.log is not a folder
#   $ mkdir a.log
#   a.log exists already
#   $ mkdir lost
#   lost exists already
#   $ mkdir -p link/x
#   creates 1 folder: link/x
#   $ mkdir "my folder" -- -odd
#   creates 2 folders: my folder  -odd
#   $ mkdir {2026,2027}
#   creates 2 folders: 2026  2027
#   $ mkdir -m 888 new
#   888 is not a mode, so mkdir will refuse
#   $ mkdir -m 0 new new/sub
#   creates 1 folder: new
#   you may not change what is in new by then
#   $ mkdir -p new/../other
#   no preview: new/../other leads back out of a folder that is not there yet
#   $ mkdir closed/x
#   no preview: you may not look inside closed
#   $ mkdir -p /etc/new
#   no preview: you may not change what is in /etc

_owl_mkdir() {
  _owl_load chmod || return
  local mask a t c w x f i=-1 n new made=0 bits parents opts path=() rest mc=(); local -A val=() done=(); local real=()
  _owl_all "$@" && _owl_options pvZm: 'parents/p verbose/v mode/m: context/Z::' "${reply[@]}" || return
  [[ ${val[Z]} ]] && { why="--context=${val[Z]} is not covered yet"; return; }
  (( ${#args[@]} )) || { last=fail; return; }
  [[ $opts == *m* ]] || _owl_umask_for
  if [[ $opts == *m* ]]; then
    _owl_mode "${val[m]}" || { _owl_fails "${val[m]:-an empty word} is not a mode, so mkdir will refuse"; return; }
    _owl_umask_for || return; _owl_adjust 511 1 $mask; bits=$new
  fi
  bits=${bits:-$(( 0777 & ~mask ))} parents=$(( 0777 & ~mask | 0300 ))
  _owl_enough; _owl_real "${args[@]}" || return
  for a in "${args[@]}"; do
    (( i++ )); [[ $a ]] || { _owl_fails "a folder needs a name"; continue; }
    t=${a%"${a##*[!/]}"}; t=${t:-/} n=0
    if [[ -e $t || -L $t ]]; then
      if [[ $opts != *p* ]]; then _owl_fails "$t exists already"; elif [[ ! -d $t ]]; then _owl_fails "$t is not a folder"; fi
      continue
    fi
    IFS=/ read -r -d '' -a path <<<"$t/"                                   # step by step, as mkdir -p goes
    unset "path[-1]"
    f=; [[ $t == /* ]] && f=/
    for (( x = 0; x < ${#path[@]}; x++ )); do
      c=${path[x]}; [[ $c ]] || continue
      [[ -d $f$c/ ]] && { f+=$c/; continue; }
      if [[ $c == . ]] && (( me )); then                       # new/. needs to go into a folder that this command made with -m
        w=${real[i]}; for rest in "${path[@]:x+1}"; do [[ $rest && $rest != @(.|..) ]] && w=${w%/*}; done
        t=${done[$w]}; [[ $t ]] && (( ! (t & 0100) )) && { _owl_fails "you may not look inside ${f%/} by then"; break; }
      fi
      [[ $c == . ]] && { (( x == ${#path[@]} - 1 )) && [[ $opts != *p* ]] && _owl_fails "$a exists already"; continue; }
      [[ -e $f$c || -L $f$c ]] && { _owl_fails "$f$c is not a folder"; break; }
      _owl_hidden "$f$c" && return
      w=${real[i]}; for rest in "${path[@]:x+1}"; do                       # the full path of this step
        [[ $rest == .. ]] && { why="$a leads back out of a folder that is not there yet"; return; }; [[ $rest && $rest != . ]] && w=${w%/*}
      done
      if [[ ! ${done[$w]} ]]; then
        (( x < ${#path[@]} - 1 )) && [[ $opts != *p* ]] && { _owl_fails "there is no folder $f$c"; break; }
        t=${w%/*}; t=${done[$t]}; if [[ $t ]] && (( me && (t & 0300) != 0300 )); then _owl_fails "you may not change what is in ${f%/} by then"; break; fi
        [[ $c == *[*?]* ]] && note+=("nothing matches $c, so that becomes the name")
        make+=("$f$c") kind[$f$c]=d n=1
        if (( x < ${#path[@]} - 1 )); then done[$w]=$parents; else done[$w]=$((bits | 01000000)); fi
      elif (( x == ${#path[@]} - 1 )) && [[ $opts != *p* ]]; then _owl_fails "$a exists already"
      fi
      f+=$c/
    done
  done
}
END_OF_THIS_PART
cat > "$1/mkfifo.bash" <<'END_OF_THIS_PART' || return
# mkfifo: makes named pipes
# kind: 1
# options: -Z, -m 600, --mode=600, --context
# declined: --context=some
# folder: echo 'GET / 200' > a.log; mkdir old closed; ln -s nowhere lost; ln -s old link; chmod 0 closed
# examples:
#   $ mkfifo pipe
#   creates 1 file: pipe
#   $ mkfifo pipe old/pipe
#   creates 2 files: pipe  old/pipe
#   $ mkfifo pipe ./pipe
#   creates 1 file: pipe
#   ./pipe exists already
#   $ mkfifo link/pipe old/pipe
#   creates 1 file: link/pipe
#   old/pipe exists already
#   $ mkfifo a.log
#   a.log exists already
#   $ mkfifo lost
#   lost exists already
#   $ mkfifo nofolder/pipe
#   there is no folder nofolder
#   $ mkfifo pipe/
#   there is no folder pipe/
#   $ mkfifo "my pipe" -- -odd
#   creates 2 files: my pipe  -odd
#   $ mkfifo -m 4600 pipe
#   mkfifo takes only r, w and x in a mode
#   $ mkfifo -m 9 pipe
#   9 is not a mode, so mkfifo will refuse
#   $ mkfifo closed/pipe
#   no preview: you may not look inside closed

# _owl_new names... : files that must not be there yet, for mkfifo and mknod
_owl_new() {
  local a i=-1 real=(); local -A made=()
  _owl_real "$@" || return
  for a in "$@"; do
    (( i++ )); [[ $a ]] || { _owl_fails "a file needs a name"; continue; }
    if [[ -e $a || -L $a || ${made[${real[i]}]} && $a != */ ]]; then _owl_fails "$a exists already"; continue; fi
    _owl_hidden "$a" && return
    [[ $a == */ ]] && { _owl_fails "there is no folder $a"; continue; }
    [[ $a == */* && ! -d ${a%/*}/ ]] && { _owl_fails "there is no folder ${a%/*}"; continue; }
    make+=("$a") made[${real[i]}]=1
  done
}
_owl_new_mode() { # the mode after -m, for a file
  local new mc=(); [[ $opts == *m* ]] || return 0
  _owl_mode "${val[m]}" || { _owl_fails "${val[m]:-an empty word} is not a mode, so $cmd will refuse"; return 1; }
  _owl_umask_for || return; _owl_adjust 438 0 $mask; (( new <= 0777 )) || { _owl_fails "$cmd takes only r, w and x in a mode"; return 1; }
}

_owl_mkfifo() {
  _owl_load chmod || return
  local opts; local -A val=()
  _owl_all "$@" && _owl_options Zm: 'mode/m: context/Z::' "${reply[@]}" || return
  [[ ${val[Z]} ]] && { why="--context=${val[Z]} is not covered yet"; return; }
  (( ${#args[@]} )) || { last=fail; return; }
  _owl_new_mode || return; _owl_enough; _owl_new "${args[@]}"
}
END_OF_THIS_PART
cat > "$1/mknod.bash" <<'END_OF_THIS_PART' || return
# mknod: makes pipes and the files that stand for devices
# kind: 1
# options: -Z, -m 600, --mode=600, --context
# declined: --context=some
# folder: echo 'GET / 200' > a.log; mkdir old closed; ln -s nowhere lost; chmod 0 closed
# examples:
#   $ mknod pipe p
#   creates 1 file: pipe
#   $ mknod old/pipe p
#   creates 1 file: old/pipe
#   $ mknod "my pipe" p
#   creates 1 file: my pipe
#   $ mknod a.log p
#   a.log exists already
#   $ mknod lost p
#   lost exists already
#   $ mknod nofolder/pipe p
#   there is no folder nofolder
#   $ mknod disk b 8 0
#   only root may make a device
#   $ mknod disk b 8
#   mknod needs two numbers after b
#   $ mknod pipe p 1 2
#   mknod will refuse 1, because nothing may come after p
#   $ mknod disk x 8 0
#   mknod does not know the type x, only b, c, u and p
#   $ mknod disk b 8 zero
#   zero is not a number mknod can use
#   $ mknod -m 9 pipe p
#   9 is not a mode, so mknod will refuse
#   $ mknod closed/pipe p
#   no preview: you may not look inside closed

_owl_mknod() {
  _owl_load chmod && _owl_load mkfifo || return
  local opts n i k; local -A val=()
  _owl_all "$@" && _owl_options Zm: 'mode/m: context/Z::' "${reply[@]}" || return
  [[ ${val[Z]} ]] && { why="--context=${val[Z]} is not covered yet"; return; }
  _owl_new_mode || return
  (( ${#args[@]} > 1 )) || { last=fail; return; }
  n=4; [[ ${args[1]} == p* ]] && n=2
  (( ${#args[@]} < n )) && { _owl_fails "mknod needs two numbers after ${args[1]}"; return; }
  (( ${#args[@]} > n )) && { _owl_fails "mknod will refuse ${args[n]}, because nothing may come after ${args[n-1]}"; return; }
  if [[ ${args[1]} != p* ]]; then
    [[ ${args[1]} == [bcu]* ]] || { _owl_fails "mknod does not know the type ${args[1]}, only b, c, u and p"; return; }
    for i in "${args[@]:2}"; do
      [[ $i =~ ^(0[xX][0-9a-fA-F]+|0[0-7]*|[1-9][0-9]*)$ ]] || { _owl_fails "$i is not a number mknod can use"; return; }
      (( ${#i} < 8 )) || { why="a device number as large as $i is not covered yet"; return; }
    done
    (( args[2] < 4096 && args[3] < 1048576 )) || { why="device numbers as large as these are not covered yet"; return; }
  fi
  n=${#make[@]}; _owl_new "${args[0]}"; [[ $why || ${args[1]} == p* ]] && return
  (( ${#make[@]} > n )) || return 0
  if (( me )); then make=("${make[@]:0:n}"); _owl_fails "only root may make a device"; return; fi
  _owl_can 27; case $? in
    1) why="in a container like this one, root may not be allowed to make a device"; return ;;
    2) make=("${make[@]:0:n}"); _owl_fails "in this container, not even root may make a device"; return ;;
  esac
  k=char; [[ ${args[1]} == b* ]] && k=block; i=$(( args[2] )):$(( args[3] ))
  if [[ -e /sys/dev/$k/$i ]]; then i=$(realpath -- "/sys/dev/$k/$i"); note+=("${args[0]} will be another way to reach the device ${i##*/}"); else note+=("there is no device $i at the moment"); fi
}
END_OF_THIS_PART
cat > "$1/mktemp.bash" <<'END_OF_THIS_PART' || return
# mktemp: makes an empty file or folder with a name nobody else has
# kind: 1
# options: -d, -q, -u, -p old, --directory, --quiet, --dry-run, --tmpdir=old, --suffix=.log
# declined: none
# folder: mkdir old closed; chmod 0 closed
# examples:
#   $ mktemp new.XXXX
#   creates 1 file: new.XXXX
#   the last Xs become random letters
#   $ mktemp
#   creates 1 file: /tmp/tmp.XXXXXXXXXX
#   the last Xs become random letters
#   $ mktemp -d
#   creates 1 folder: /tmp/tmp.XXXXXXXXXX
#   the last Xs become random letters
#   $ mktemp -d old/new.XXXXXX
#   creates 1 folder: old/new.XXXXXX
#   the last Xs become random letters
#   $ mktemp -p old
#   creates 1 file: old/tmp.XXXXXXXXXX
#   the last Xs become random letters
#   $ mktemp -p old -d XXXX.d
#   creates 1 folder: old/XXXX.d
#   the last Xs become random letters
#   $ mktemp --suffix=.log new.XXX
#   creates 1 file: new.XXX.log
#   the last Xs become random letters
#   $ mktemp --suffix=.log new.XXX.txt
#   with --suffix, the name must end in X
#   $ mktemp newXX
#   mktemp needs at least three X in a row, in the last part of the name
#   $ mktemp new
#   mktemp needs at least three X in a row, in the last part of the name
#   $ mktemp nofolder/XXXX
#   there is no folder nofolder
#   $ mktemp -p old /tmp/XXXX
#   with a folder for it, the name may not start with /
#   $ mktemp -t old/XXXX
#   with -t, the name may not have a / in it
#   $ mktemp a.XXX b.XXX
#   mktemp takes only one name
#   $ mktemp "my XXXX"
#   creates 1 file: my XXXX
#   the last Xs become random letters
#   $ mktemp -u new.XXXX
#   $ TMPDIR=old mktemp
#   no preview: TMPDIR is set for this command only
#   $ mktemp closed/XXX
#   no preview: you may not look inside closed

_owl_mktemp() { # the letters that take the place of the last Xs are random, so the name is shown with its Xs
  local opts t d tmp=/tmp set= suffix f; local -A val=()
  _owl_all "$@" && _owl_options dp:qtu 'directory/d quiet/q dry-run/u suffix/s: tmpdir/p::' "${reply[@]}" || return
  (( ${#args[@]} < 2 )) || { _owl_fails "mktemp takes only one name"; return; }
  [[ " ${words[*]}" == *' TMPDIR='* ]] && { why="TMPDIR is set for this command only"; return; }
  [[ ${TMPDIR@a} == *x* && $TMPDIR ]] && tmp=$TMPDIR set=1
  if (( ${#args[@]} )); then t=${args[0]}; else t=tmp.XXXXXXXXXX; [[ $opts == *[pt]* ]] || opts+=p; fi
  if [[ $opts == *s* ]]; then suffix=${val[s]}; [[ $t == *X ]] || { _owl_fails "with --suffix, the name must end in X"; return; }
  else suffix=; [[ $t == *X* ]] && suffix=${t##*X}; t=${t%"$suffix"}; fi
  [[ $suffix != */* && $t == *XXX ]] || { _owl_fails "mktemp needs at least three X in a row, in the last part of the name"; return; }
  if [[ $opts == *t* ]]; then
    [[ $t != */* ]] || { _owl_fails "with -t, the name may not have a / in it"; return; }
    d=$tmp; [[ $set ]] || d=${val[p]-/tmp}
  elif [[ $opts == *p* ]]; then
    [[ $t != /* ]] || { _owl_fails "with a folder for it, the name may not start with /"; return; }
    d=${val[p]:-$tmp}
  else d=; fi
  [[ $scrub && $set && $opts == *[pt]* && ( $opts == *t* || ! ${val[p]} ) ]] && { why="$scrub may leave TMPDIR out"; return; }
  [[ $d ]] && t=${d%/}/$t
  [[ $opts == *u* ]] && return                                             # only prints a name
  f=$t$suffix
  _owl_hidden "$f" && return
  [[ $f == */* && ! -d ${f%/*}/ ]] && { _owl_fails "there is no folder ${f%/*}"; return; }
  make+=("$f"); [[ $opts == *d* ]] && kind[$f]=d
  note+=("the last Xs become random letters")
}
END_OF_THIS_PART
cat > "$1/mv.bash" <<'END_OF_THIS_PART' || return
# mv: moves or renames files and folders
# kind: 1
# options: -b, -f, -i, -n, -S .bak, -t old, -T, -u, -v, -Z, --backup, --backup=numbered, --context, --debug, --exchange, --force, --interactive, --no-clobber,
#     --no-copy, --no-target-directory, --strip-trailing-slashes, --suffix=.bak, --target-directory=old, --update, --update=none, --verbose
# declined: -n --backup
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub; echo x > old/a.log; echo 1 > 'my file'; ln -s a.log link; touch -d 2020-01-01 b.log
# examples:
#   $ mv a.log c.log
#   moves a.log to c.log
#   $ mv a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   $ mv a.log b.log old
#   moves 2 items to old/
#   overwrites 1 file (2 B): old/a.log
#   $ mv -t old a.log b.log
#   moves 2 items to old/
#   overwrites 1 file (2 B): old/a.log
#   $ mv 'my file' new
#   moves my file to new
#   $ mv -b a.log b.log
#   moves a.log to b.log
#   keeps the old b.log as b.log~
#   $ mv --backup=numbered a.log old
#   moves a.log to old/a.log
#   keeps the old old/a.log as old/a.log.~1~
#   $ mv -u a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   $ mv -u b.log a.log
#   a.log is not older, so -u leaves it alone
#   $ mv -n a.log b.log
#   b.log exists, so -n leaves it alone
#   $ mv -i a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   it will ask before overwriting
#   $ mv -T a.log old
#   old is a folder, so mv will refuse
#   $ mv -- -odd new
#   -odd does not exist
#   $ mv link old
#   moves link to old/link
#   $ mv old old/sub
#   old cannot go inside itself, so mv will refuse
#   $ mv a.log nofolder/
#   nofolder/ is not a folder, so mv will refuse
#   $ mv nofile old
#   nofile does not exist
#   $ mv a.log a.log
#   a.log and a.log are the same file
#   $ mv *.txt old
#   nothing matches *.txt
#   $ mv src/../a.log a.log old
#   moves a.log to old/a.log
#   overwrites 1 file (2 B): old/a.log
#   src/../a.log does not exist

# mv, cp and install share what follows. It goes through the same questions in the same order as copy_internal() in coreutils.
_owl_place() { # mv|cp|install : reads the options in flags, and works out where each source lands
  local verb=$1 n=${#args[@]} s bare t f v w i dest base dir into= src keys=() real_src=() at=0 k here odd= asks= left= intree= bk
  local exact= rec= deref= never= links= force= mode= dates= inter= keep= newer= bak= end= hollow= tidy= anew= hard= sym= parents= strip= alone= follow= exch= nocopy= stay_on= release= tdir=()
  local unasked=; [[ $verb == cp ]] && unasked=' without -r'
  local way= from= fresh=0; local -A seen=() copied=() gone=() above=() landed=() built=() highest=() device=() shut=()
  for f in "${flags[@]}"; do
    v=${f#*=}
    case $f in
      --interactive) inter=1 keep= ;; --no-clobber) keep=-n inter= ;; --force) if [[ $verb == mv ]]; then inter= keep=; else force=1; fi ;;
      --recursive) rec=1 ;; --archive) rec=1 deref=never links=1 mode=1 dates=1 ;; -d) deref=never links=1 ;;
      --no-dereference) deref=never ;; --dereference) deref=always ;; -H) deref=named ;;
      --link) hard=1 ;; --symbolic-link) sym=1 ;; --remove-destination) anew=1 ;; --attributes-only) hollow=1 ;;
      --parents | --path) parents=1 ;; --strip-trailing-slashes) strip=1 ;; --one-file-system) stay_on=-xdev ;;
      -p | --preserve) mode=1 dates=1 ;;
      --preserve=* | --no-preserve=*)
        w=1; [[ $f == --no* ]] && w=
        while :; do
          _owl_pick "${f%%=*}" "${v%%,*}" mode timestamps ownership links context xattr all || return
          case ${reply[0]} in
            mode) mode=$w ;; timestamps) dates=$w ;; links) links=$w ;; all) mode=$w links=$w dates=$w ;;
            context) [[ ! $w || -e /sys/fs/selinux/enforce ]] || { _owl_fails "this system has no SELinux, so $f will stop $verb"; return; } ;;
          esac
          [[ $v == *,* ]] || break; v=${v#*,}
        done ;;
      --update) newer=older ;;
      --update=*) _owl_offers "$f" 'update[=' || return
        if _owl_has '' interactive || _owl_has '' no-clobber || { [[ $verb == mv ]] && _owl_has '' force; }; then
          _owl_release; [[ $release == *" 9."[34] ]] && { why="$cmd ${release##* } mixes up $f with -i, -n and -f"; return; }; fi
        _owl_pick --update "$v" all none none-fail older || return
        newer=${reply[0]}; [[ $newer == all ]] && newer=; [[ $newer == none-fail ]] && { _owl_offers "$f" none-fail || return; } ;;
      --debug) _owl_offers "$f" "$f" || return ;;
      --no-copy) nocopy=1; _owl_offers "$f" "$f" || return ;;
      --exchange) exch=1; _owl_offers "$f" "$f" || return ;;
      --keep-directory-symlink) follow=1; _owl_offers "$f" "$f" || return ;;
      --sparse=*) _owl_pick --sparse "$v" auto always never || return ;;
      --reflink) v=always ;;&
      --reflink=*) _owl_pick --reflink "$v" auto always never || return; v=${reply[0]} ;;&
      --reflink*) [[ $v == always ]] && { why="--reflink works only on some disks, and only cp can find out"; return; } ;;
      --target-directory=*) (( ${#tdir[@]} )) && { _owl_fails "only one -t is allowed"; return; }; tdir=("$v") ;;
      --no-target-directory) alone=1 ;;
    esac
  done
  _owl_backups || return
  [[ $hard && $sym ]] && { _owl_fails "-l and -s do not go together"; return; }
  [[ $newer == none* && ! $keep ]] && keep=--update=$newer newer=
  [[ $keep ]] && newer=
  [[ $bak && ( $keep || $exch ) ]] && { why="a backup with ${keep:---exchange} ends differently in different versions of $verb"; return; }
  if [[ $verb == install ]]; then anew=1 deref=always; elif [[ $verb == mv ]]; then rec=1 deref=never
  elif [[ ! $deref ]]; then deref=always; [[ $rec && ! $hard ]] && deref=never; fi
  (( n > ! ${#tdir[@]} )) || { last=fail; return; }
  src=("${args[@]}")
  if [[ $alone ]]; then
    (( ${#tdir[@]} )) && { _owl_fails "-t and -T do not go together"; return; }
    (( n == 2 )) || { _owl_fails "$verb -T takes two names"; return; }
  fi
  if (( ${#tdir[@]} )); then
    dest=${tdir[0]} into=1; [[ $dest && -d $dest ]] || [[ $lead && $dest && ! -e $dest && ! -L $dest ]] || { _owl_hidden "$dest" || _owl_fails "${dest:-an empty name} is not a folder, so $verb will refuse"; return; }
  else
    dest=${args[n-1]}; src=("${args[@]:0:n-1}"); [[ -d $dest && ! $alone ]] && into=1
  fi
  if [[ $strip && ! ( $verb == mv && ${#src[@]} -eq 1 && ${#tdir[@]} -eq 0 && ! $alone ) ]]; then   # mv with two names tries before it strips
    for i in "${!src[@]}"; do s=${src[i]}; s=${s%"${s##*[!/]}"}; src[i]=${s:-${src[i]:0:1}}; done
    if [[ $verb == mv && $alone && $dest == *[!/]*/ ]]; then _owl_release; [[ $release == *" "[1-8].* ]] || dest=${dest%"${dest##*[!/]}"}; fi  # before 9.0 only the source
  fi
  [[ $parents && ! $into ]] && { _owl_fails "--parents needs a folder to copy into"; return; }
  if [[ ! $into && ( ${#src[@]} -gt 1 || $dest == */ || ! $dest ) ]]; then
    if [[ $verb == mv && $bak$exch && $dest == *[!/]*/ ]]; then            # the slash counts only once the old one has been moved aside
      s=; [[ -d ${src[0]} && ! -L ${src[0]%"${src[0]##*[!/]}"} ]] && s=1; f=${dest%"${dest##*[!/]}"}
      [[ $bak && ! $s && -d $f && ! -L $f || $s && -e $f && ! -d $f ]] && { why="$dest ends with a slash, and only one of the two is a folder"; return; }
    fi
    if [[ ${#src[@]} -eq 1 && $dest == *[!/]* && ! -L ${dest%"${dest##*[!/]}"} ]] && [[ -d $dest || -d ${src[0]} && ! -L ${src[0]} && $rec ]]; then dest=${dest%"${dest##*[!/]}"}
    elif [[ -d $dest && $alone && $newer$keep ]]; then why="$dest is a link to a folder, which is not covered yet with $verb -T and -u or -n"; return
    else _owl_hidden "$dest" || _owl_fails "${dest:-an empty name} is not a folder, so $verb will refuse"; return; fi
  fi
  if [[ ! $into && ! $lead && $dest == */* && ! -d ${dest%/*}/ ]]; then _owl_hidden "${dest%/*}" || _owl_fails "there is no folder ${dest%/*}, so $verb will refuse"; return; fi
  if [[ $lead ]]; then                                                   # install -D makes them even when the file is missing
    if [[ $into ]]; then _owl_folders "$dest" || return; elif [[ $dest == */* ]]; then _owl_folders "${dest%/*}" || return; fi
  fi
  if (( ${#src[@]} > 1 )); then
    _owl_once "${src[@]}" "$dest/." || return; real_src=("${keys[@]}"); here=$(builtin pwd -P)
    [[ $bak$parents$hard$sym$exch$newer$hollow || $anew && $verb == cp || $deref == named || $rec && $deref == always ]] && ! _owl_apart && return
  fi
  for s in "${src[@]}"; do
    k=${real_src[at++]} base=
    [[ $way ]] && _owl_shuts; way=
    if [[ $parents && $s == */* ]]; then                                   # cp makes these folders first, whatever comes of the file
      [[ /$s/ == */../* ]] && { why="--parents with .. is not covered yet"; return; }
      _owl_tidy "$s"; f=${s%"${s##*[!/]}"}; [[ $f == */* ]] && f=${f%/*} || f=
      w=$f fresh=${#make[@]}
      while [[ $f && ! -d $f ]]; do [[ $f == */* ]] && f=${f%/*} || f=; done      # as far as they are there
      _owl_tidy "$f"; v=${dest%/}${tidy:+/$tidy}
      _owl_shut "$v" || { [[ $why ]] && return; continue; }
      _owl_folders "$v" || { [[ $why ]] && return; continue; }
      [[ $f == "$w" ]] && way=$tidy from=; [[ $way && $s == /* ]] && from=/
    fi
    if [[ ! -e $s && ! -L $s ]]; then
      f=$k; while [[ $f == */* ]]; do [[ ${landed[$f]} ]] && { why="$s may be there by then"; return; }; f=${f%/*}; done
      _owl_missing "$s"; continue
    fi
    bare=${s%"${s##*[!/]}"}; [[ $bare ]] || { why="copying or moving $s is not covered yet"; return; }      # without slashes at the end
    case $bare in
      . | .. | */. | */..)
        if [[ $verb == mv ]]; then f=${dest%"${dest##*[!/]}"}${into:+/${bare##*/}}; [[ $inter && $bak && $s -ef $f && $bare != "$f" ]] && { why="$s and $f are the same folder, and it is unclear if mv asks"; return; }; [[ $inter && ( -e $f || -L $f ) && ! $keep && ! $s -ef $f ]] && { asks=1; (( ${#src[@]} > 1 )) && { why="$s may be gone by then"; return; }; }; if [[ $keep && ( $into || -e $dest || -L $dest ) ]]; then _owl_leaves "$dest"; else _owl_fails "mv cannot move $s"; fi; continue; fi
        [[ $rec ]] || { _owl_fails "$s is a folder, so $verb skips it$unasked"; continue; }
        [[ $parents || ${#src[@]} -gt 1 ]] && { why="$s together with other names or --parents is not covered yet"; return; } ;;
      *) base=${bare##*/} ;;
    esac
    if [[ $k ]]; then                                                    # the names before this one have been moved or copied by now
      [[ $odd ]] && ! _owl_plain "$s" "$k" && { why="$s goes through a link or .., and what comes before it may be gone by then"; return; }
      [[ ${above[$k]} ]] && { why="$s overlaps with something that moves first"; return; }
      f=$k; while [[ $f == */* ]]; do
        f=${f%/*}; [[ ${gone[$f]} ]] && { why="$s overlaps with something that moves first"; return; }
        [[ ${landed[$f]} ]] && { why="$s is inside ${landed[$f]}, which changes first"; return; }
      done
    fi
    if [[ $parents ]]; then _owl_tidy "$s"; t=${dest%/}/$tidy; else t=$dest; [[ $into ]] && t=${dest%/}/$base; fi
    dir=; [[ -d $s && ! ( -L $s && ( $deref == never || ! $rec ) ) ]] && dir=1
    if [[ $verb != mv && -d $s && ! $rec && ! ( -L $s && $deref == never ) ]]; then _owl_fails "$s is a folder, so $verb skips it${unasked}"; continue; fi
    if [[ ${seen[$t]} ]]; then                                           # an earlier name already landed here
      f=${seen[$t]}; _owl_once "$s" "$f" || return
      if (( ${#reply[@]} == 1 )) && [[ $verb != install ]]; then
        v=${s%/*} w=${f%/*}; v=${v%"${v##*[!/]}"} w=${w%"${w##*[!/]}"}      # link//x is behind the link too
        [[ $verb == cp && $s != "$f" && -L $bare && ( $s == */ || $f == */ ) ]] && { why="$s is $f again, once as a link and once as what it leads to"; return; }
        [[ $verb == cp && ! $dir && $s != "$f" && ( $s == */* && -L $v || $f == */* && -L $w ) ]] && { why="$s is $f again, through a link"; return; }
        if [[ $verb == cp ]]; then note+=("$s comes up twice, so cp copies it once"); else _owl_fails "$s has moved already, so mv cannot find it"; fi
      elif [[ $compare && ! $dir ]]; then why="$s and $f would both become $t, and what -C does then is not covered yet"; return
      elif [[ $keep && ( $verb == mv || ! $dir ) ]]; then _owl_leaves "$t" "by then"
      elif [[ $dir && -d $f && ! -L $f ]]; then why="two folders would both become $t"; return
      else [[ $inter && ( $verb == mv || ! $dir ) ]] && asks=1; _owl_fails "two sources share the name ${t##*/}, so $verb will refuse the second"; fi
      continue
    fi
    [[ ! $parents ]] || _owl_shut "$t" || { [[ $why ]] && return; continue; }
    if [[ $verb == mv ]]; then _owl_shift "$s" "$t"; else _owl_put "$s" "$t"; fi || { [[ $why ]] && return; continue; }
    seen[$t]=$s
    [[ $k ]] && landed[${real_src[-1]}/$base]=$t
    if [[ $k && $verb == mv ]]; then
      [[ $dir || -L $bare ]] && odd=1
      for f in "$k" "${real_src[-1]}/$base"; do gone[$f]=1; while [[ $f == */* ]]; do f=${f%/*}; above[${f:-/}]=1; done; done
    fi
  done
  (( left > 1 )) && note+=("$(( left - 1 )) more files stay as they are")
  [[ $asks ]] && note+=("it will ask before overwriting")
  [[ $mode$dates ]] && keeps=1; return 0
}
_owl_shuts() { # once a file is there, cp --parents gives the folders on its way (way, seen from the folder "from") the permissions of the originals
  local p= q f rest=$way/ m now bare=; local -A new=()
  (( me && ${#src[@]} > 1 )) || return 0
  for q in "${make[@]:fresh}"; do [[ ${built[$q]} ]] && new[$q]=1; done; (( ${#new[@]} )) || return 0   # all there already: cp leaves them alone
  for f in "${flags[@]}"; do [[ $f == --no-preserve=* && ,${f#*=} == *,@(m|a)* ]] && bare=1; done
  while [[ $rest ]]; do
    p+=${p:+/}${rest%%/*} rest=${rest#*/} q=${dest%/}/$p
    [[ ${new[$q]} || $mode ]] || continue                                  # with -p, one new folder is enough to change all of them
    m=$(( 8#$(stat -L -c %a -- "$from$p") )); [[ $bare && ! $mode ]] && m=$(( 0777 ))
    now=$m; [[ $mode ]] || now=$(( m & ~8#$(umask) ))
    if [[ ${built[$q]} ]]; then (( (now & 0300) == 0300 )) || { shut[$q]=$from$p; (( (m & 0300) == 0300 )) && shut[$q]='?'; }
    else now=$(( 8#$(stat -L -c %a -- "$q") )); (( (now ^ m) & 0300 )) && shut[$q]='?'; fi
  done
}
_owl_shut() { # path : can cp --parents still make it?
  local p=$1
  while [[ $p == */* ]]; do
    p=${p%/*}; [[ ${shut[$p]} ]] || continue
    [[ ${shut[$p]} == '?' ]] && { why="cp changes the permissions of $p before it gets to ${1##*/}"; return 1; }
    [[ -e $1 || ${built[$1]} ]] || { _owl_fails "cp makes $p read-only like ${shut[$p]}, so ${1##*/} cannot go into it"; return 1; }
  done; return 0
}
_owl_tidy() { # path : without /, // and . where they say nothing, into tidy
  local p rest=$1/; tidy=
  while [[ $rest ]]; do p=${rest%%/*} rest=${rest#*/}; [[ $p && $p != . ]] && tidy+=${tidy:+/}$p; done
  return 0
}
_owl_apart() { # have the sources nothing to do with each other, nor with where they land? Then each can be judged on its own
  local i p; local -A at=()
  for i in "${!src[@]}"; do
    p=${src[i]%"${src[i]##*[!/]}"}; [[ $parents ]] || p=${p##*/}
    for p in "${real_src[i]}" "${real_src[-1]}/$p" ${bak:+"${real_src[-1]}/$p$end"}; do [[ ${at[/$p]} ]] && break 2; at[/$p]=1; done
    p=
  done
  [[ $p ]] || for i in "${!at[@]}"; do p=$i; while [[ $p == /*/* ]]; do p=${p%/*}; [[ ${at[$p]} ]] && break 2; done; p=; done
  [[ $p ]] || return 0
  why="names that have to do with each other are not covered yet with these options"; return 1
}
_owl_leaves() { # path [by then] : it stays as it is
  local w=", so $keep leaves it alone"
  if [[ $keep == *fail ]]; then _owl_fails "$1 exists${2:+ $2}, so $verb refuses it"; return; fi
  (( intree && left++ )) || if [[ $newer ]]; then note+=("$1 is not older, so -u leaves it alone"); else note+=("$1 exists${2:+ $2}$w"); fi
  [[ $keep != -n || $last == fail ]] || last=maybe                         # coreutils 9.2 to 9.4 call this an error
}
_owl_older() { # source target : is the target older, so that -u goes on? Two links are compared as links, not as what they lead to
  local a b
  if [[ ( -L $1 && $never ) || ( -L $2 && $lst ) ]] || [[ $mode && $1 -nt $2 && ! $exact ]] && ! _owl_exact "$2"; then
    a=-L b=-L; [[ $never ]] && a=; [[ $lst ]] && b=
    a=$(stat $a -c %.9Y -- "$1" 2>/dev/null) b=$(stat $b -c %.9Y -- "$2" 2>/dev/null)
    [[ $mode && $b == *.000000000 ]] && (( ${a%.*} - ${b%.*} < 3 && ${a%.*} >= ${b%.*} )) && [[ $a != *.000000000 ]] && { why="the disk of $2 may keep less exact times, and then it is not older"; return 1; }
    (( 10#${a/.} > 10#${b/.} ))
  else [[ $1 -nt $2 ]]; fi
}
_owl_exact() { # path : does its disk keep times exactly? One look is enough
  [[ $mode && ! ( -L $1 && $lst ) && ! $link ]] || return
  [[ $(stat -f -c %T -- "$1") == @(ext2/ext3|xfs|btrfs|tmpfs|overlayfs|zfs|f2fs) ]] && exact=1
}
_owl_folders() { # path : makes the folders on the way to it that are missing, and the last one too
  local p=$1 todo=()
  while [[ $p && ! -e $p && ! ${built[$p]} ]]; do
    [[ -L $p ]] && { _owl_fails "$p is a broken link, so $verb cannot make that folder"; return 1; }
    todo=("$p" "${todo[@]}"); [[ $p == */* ]] || break; p=${p%/*}; p=${p%"${p##*[!/]}"}
  done
  [[ $p && -e $p && ! -d $p ]] && { _owl_fails "$p is not a folder, so $verb will refuse"; return 1; }
  for p in "${todo[@]}"; do [[ ${p##*/} == @(.|..) ]] && { why="$1 goes through . or .. in a folder that is not there yet"; return 1; }; make+=("$p"); kind[$p]=d; built[$p]=1; done
  return 0
}

# Backups: bak is simple, numbered, existing or nothing, and end is what a simple one adds to the name.
_owl_backups() {
  local f v= on= given_end=
  for f in "${flags[@]}"; do
    case $f in --backup) on=1 ;; --backup=*) on=1 v=${f#*=} ;; --suffix=*) on=1 given_end=1 end=${f#*=} ;; esac
  done
  [[ $on ]] || return 0
  highest=()
  [[ $v ]] || { _owl_environment VERSION_CONTROL || return; v=${reply[0]}; }
  [[ $given_end ]] || { _owl_environment SIMPLE_BACKUP_SUFFIX || return; end=${reply[0]}; }
  [[ $end && $end != */* ]] || end='~'
  if [[ $v ]]; then _owl_pick --backup "$v" 'none|off' 'simple|never' 'existing|nil' 'numbered|t' || return; bak=${reply[0]#none}
  else bak=existing; fi
}
_owl_backup_name() { # path : the name its old version gets, into bk
  local p=${1%"${1##*[!/]}"} b d=./ f m; b=${p##*/}; [[ $p == */* ]] && d=${p%/*}/
  if [[ $bak != simple && ! ${highest[$d]} ]]; then                         # one look at each folder is enough
    highest[$d]=1; [[ ! -d $d ]] || _owl_listed "$d" || return
    while IFS= read -r -d '' f; do
      [[ $f =~ ^(.*)\.~([1-9][0-9]*)~$ ]] || continue; b=$d${BASH_REMATCH[1]} f=${BASH_REMATCH[2]}
      (( ${#f} > 17 )) && { why="the numbers of the backups of $b are too long"; return 1; }
      (( f > ${highest[$b]:-0} )) && highest[$b]=$f
    done < <(find "${d/#-/./-}" -mindepth 1 -maxdepth 1 -name '*.~[1-9]*~' -printf '%f\0' 2>/dev/null)
  fi
  m=${highest[$d${p##*/}]:-0}; [[ $bak == simple ]] && m=0
  if (( m )) || [[ $bak == numbered ]]; then bk=$p.~$(( m + 1 ))~; else bk=$p$end; fi
  f=${bk##*/}; (( ${#f} > 60 )) && (( $(LC_ALL=C; printf %s "${#f}") > 255 )) && { why="the name of the backup may be too long"; return 1; }
  return 0
}
_owl_loses_rights() { # Linux takes the setuid and setgid bits away from a file that an ordinary user writes to, and a new file doesn't have them
  local p dropped=0 drops=
  for p in "${over[@]:n[1]}"; do [[ -u $p || -g $p ]] && [[ -f $p && ( -u $p || -x $p ) ]] && { (( dropped++ )) || drops=${p#./}; }; done
  (( dropped )) && _owl_load chmod && _owl_dropped; return 0
}
_owl_release() { [[ $release ]] || read -r release < <(LC_ALL=C command "$cmd" --version 2>/dev/null); } # only for bugs that --help can't know
_owl_backup() { # path : it gets a new name, and what had that name is gone
  _owl_backup_name "$1" || return
  if [[ $bak == simple && $into && $cmd != ln && ! $dest -ef . ]]; then     # a bug that came with 9.1 and went with 9.2
    _owl_release; [[ $release == *" 9.1" ]] && { why="$cmd 9.1 has a bug: it puts $bk into the folder you are in"; return 1; }
  fi
  [[ ! -L $1 && ! -L $bk && $1 -ef $bk ]] && { why="$1 and $bk are one file with two names"; return 1; }
  if [[ -d $bk && ! -L $bk ]]; then
    [[ -d $1 && ! -L $1 ]] && _owl_empty "$bk" || { _owl_fails "$bk is a folder that is in the way of the backup, so $verb will refuse"; return 1; }
  elif [[ -e $bk || -L $bk ]]; then
    [[ -d $1 && ! -L $1 ]] && { _owl_fails "$bk is in the way of the backup, so $verb will refuse"; return 1; }
    over+=("$bk"); swap[$bk]=1
  fi
  back+=("$1" "$bk")
}
_owl_risky() { # is the source itself the file that the backup would replace?
  [[ $bak != numbered && $s == *"${t##*/}$end" && ${s##*/} == "${t##*/}$end" && $s -ef $t$end ]] || return
  _owl_fails "the backup of $t would destroy $s, so $verb will refuse"
}

_owl_shift() { # source target : mv of one thing
  local s=$1 t=$2 bare=${1%"${1##*[!/]}"} there= dir= td= p lst=1 never=1
  [[ -d $s && ! -L $bare ]] && dir=1
  [[ -e $t || -L $t ]] && there=1; [[ -d $t && ! -L $t ]] && td=1
  if [[ $there ]]; then
    [[ $keep ]] && { _owl_leaves "$t"; return 1; }
    _owl_same_move || { [[ $why ]] && return 1; [[ $inter && $s == */ && -L $bare ]] && asks=1; _owl_fails "$s and $t are the same file"; return 1; }
    [[ $s == */ && -L $bare ]] && { why="$s is a link with a slash at the end"; return 1; }
    if [[ $newer && ! $dir ]]; then _owl_older "$s" "$t" || { [[ $why ]] || _owl_leaves "$t"; return 1; }; fi
    [[ $inter ]] && asks=1
  fi
  [[ $s == */ && -L $bare ]] && { why="$s is a link with a slash at the end"; return 1; }
  [[ $exch && ! $there ]] && { _owl_fails "$t does not exist, so there is nothing to exchange"; return 1; }
  if [[ $dir && $there && ! $td && ! $bak$exch ]]; then p="a file"; [[ -L $t ]] && p="a link"; _owl_fails "$t is $p, so mv will refuse to replace it with a folder"; return 1; fi
  [[ ! $dir && $td && ! $bak$exch ]] && { _owl_fails "$t is a folder, so mv will refuse"; return 1; }
  if [[ $there && $bak ]] && _owl_risky; then return 1; fi
  if [[ $dir && ( ! -L $t || ! $there ) ]]; then
    p=$(realpath -m -- "$s"); [[ "$(realpath -m -- "$t")/" == "$p"/* ]] && { [[ $bak && $there ]] && why="mv moves $t aside before it finds that $s cannot go inside itself" || _owl_fails "$s cannot go inside itself, so mv will refuse"; return 1; }
  fi
  if [[ $exch && $td ]]; then p=$(realpath -m -- "$t"); [[ "$(realpath -m -- "$bare")/" == "$p"/* ]] && { _owl_fails "$s is inside $t, so they cannot change places"; return 1; }; fi
  [[ $bak && $td && "$(realpath -m -- "$bare")/" == "$(realpath -m -- "$t")"/* ]] && { why="$s is inside $t, and some versions of mv move that aside and then stop"; return 1; }
  [[ $dir && $td && ! $bak$exch ]] && ! _owl_empty "$t" && { _owl_fails "$t already exists and is not empty, so mv will refuse"; return 1; }
  if [[ $nocopy || $exch ]]; then
    p=.; [[ $t == */* ]] && p=${t%/*}/
    [[ "$(stat -c '%d %m' -- "$bare")" == "$(stat -c '%d %m' -- "$p")" ]] || { _owl_fails "$t is on another disk, so mv will refuse"; return 1; }
  fi
  if [[ $exch ]]; then moved+=("$s" "$t" "$t" "$s"); return 0; fi
  if [[ $there && $bak ]]; then _owl_backup "$t" || return; elif [[ $there && ! $td ]]; then over+=("$t"); fi
  moved+=("$s" "$t")
}
_owl_same_move() { # do s and t lead to the same file, and mv stops because of it? It goes on when one of them is only a link to it
  [[ $s -ef $t ]] || { [[ -L $bare && -L $t ]] || return 0; }
  _owl_once "$s" "$t" || return
  (( ${#reply[@]} == 2 )) || return
  if [[ -L $bare && -L $t ]]; then [[ $bak || "$(stat -c %d:%i -- "$bare")" != "$(stat -c %d:%i -- "$t")" ]]
  else [[ $bak || -L $t || -L $bare && ! -d $t && "$(realpath -- "$s")" != "$(realpath -- "$t")" ]]; fi
}

_owl_put() { # source target [inside] : cp or install of one thing. inside is set for what is in a folder that was named
  local s=$1 t=$2 inside=$3 never= link= dir= lst= there= td= new= p d f skip= real
  [[ $deref == never || ( $deref == named && $inside ) ]] && never=1
  [[ -L $s && $never ]] && link=1
  [[ $link || -e $s ]] || { _owl_fails "$s is a broken link, so $verb cannot copy it"; return 1; }
  [[ ! $link && -d $s ]] && dir=1
  [[ $link || ( $dir && ! $follow ) || ( $rec && ! $dir && ! -f $s ) || $hard$sym$bak$anew ]] && lst=1
  if [[ -e $t || ( $lst && -L $t ) ]]; then there=1
  elif [[ -L $t ]]; then
    [[ $force ]] && { why="$t is a broken link"; return 1; }
    _owl_fails "$t is a broken link, so $verb will not write through it"; return 1
  fi
  [[ -d $t && ! ( $lst && -L $t ) ]] && td=1
  if [[ $force && $bak && ! $into && $s == "$t" && -f $t ]]; then _owl_backup_name "$t" || return; _owl_allow_copy "$s" "$bk"; return; fi
  if [[ $compare && $there ]]; then
    _owl_identical "$s" "$t" && { note+=("$t is like $s already, so -C leaves it alone"); return 1; }
    [[ $why ]] && return 1
  fi
  if [[ $there ]]; then
    if [[ $keep && ! $dir ]]; then _owl_leaves "$t"; return 1; fi
    if [[ $keep && $s -ef $t && ! -L $t ]]; then
      (( ${#src[@]} > 1 )) && { why="copying $s onto itself is not covered yet"; return 1; }
      _owl_leaves "$t"; return 1
    fi
    [[ $keep ]] || _owl_same_copy || { [[ $why || $? == 2 ]] && { [[ $why ]] || note+=("$t is $s already"); return 1; }; _owl_fails "$s and $t are the same file"; return 1; }
    if [[ $newer && ! $dir ]]; then _owl_older "$s" "$t" || { [[ $why ]] || _owl_leaves "$t"; return 1; }; fi
    [[ $inter && ! $dir ]] && asks=1
    if [[ $dir && ! $td && ! $bak ]]; then p="a file"; [[ -L $t ]] && p="a link"; _owl_fails "$t is $p, so $verb will refuse"; return 1; fi
    [[ ! $dir && $td ]] && { _owl_fails "$t is a folder, so $verb will refuse"; return 1; }
    [[ $dir && ! $td ]] && { why="putting a folder in the place of a file ends differently in different versions of $verb"; return 1; }
    if [[ $bak && ! $td ]]; then _owl_risky && return 1; new=1
    elif [[ ! $td ]] && [[ $anew || ( ! $hollow && ( $link || $lst && $rec && ! -f $s && $never ) ) ]]; then new=1
    elif [[ $links && ! $hollow && ! $td && ! $sym$hard ]]; then p=.; [[ $t == */* ]] && p=${t%/*}/
      ! { _owl_may w "$t" && _owl_may w "$p"; } && (( $(stat -L -c %h -- "$t") > 1 )) && new=1; fi
  fi
  if [[ $dir ]]; then _owl_tree; return; fi
  if [[ $sym ]]; then
    p=.; [[ $t == */* ]] && p=${t%/*}/
    if [[ $s != /* && ! $p -ef . ]]; then
      [[ $anew && $there && ! $bak ]] && del+=("$t")
      (( $(stat -c %h -- "$s") > 1 && ${links:-0} && ( ${#src[@]} > 1 || ${#dir} ) )) && { why="$s has a second name, and what cp -s does with both is not covered yet"; return 1; }
      _owl_fails "-s makes links to a relative name only in this folder, so cp will refuse"; return 1
    fi
  elif [[ $hard ]]; then
    p=.; [[ $t == */* ]] && p=${t%/*}/
    _owl_linkable "$s" "$p" "$never" || return
  fi
  if [[ $sym$hard ]]; then
    [[ $there && ! $new && ! $force ]] && [[ $sym || ! $inter ]] && { _owl_fails "$t exists, and -${sym:+s}${hard:+l} does not replace it without -f"; return 1; }
    new=1
  elif [[ ! $link ]]; then
    [[ -p $s || -S $s ]] && { why="$s is not a normal file"; return 1; }
    [[ $rec && ! -f $s && ! $copy_contents ]] && { why="$s is a device"; return 1; }
    _owl_may r "$s" || { why="you may not read $s"; return 1; }
    if [[ $there && ! $new ]]; then
      [[ -c $t ]] && return 0
      [[ -b $t ]] && warn+=("this writes over the disk $t itself")
      [[ -p $t || -S $t ]] && { why="$t is not a normal file"; return 1; }
      if [[ $force ]] && ! _owl_may w "$t"; then                            # cp can't open it, so it deletes it
        [[ -L $t ]] && note+=("$t is a link to a file you may not change, so -f replaces the link")
        new=1
      elif [[ -L $t ]]; then note+=("$t is a link, so the file it points to changes"); t=$(realpath -- "$t"); t=${t#"$PWD"/}; fi
      if [[ $hollow && ! $new ]]; then
        if [[ $mode ]] && [[ $(stat -L -c %a -- "$s") != $(stat -L -c %a -- "$t") ]]; then chg+=("$t"); what="permissions on"; fi
        note+=("$t keeps its text, because of --attributes-only"); return 0
      fi
    fi
  fi
  [[ $sym$link && ( ! $there || $bak ) ]] && kind[$t]=l
  if [[ ! $there ]]; then make+=("$t")
  elif [[ $bak ]]; then _owl_backup "$t" || return; make+=("$t")
  else over+=("$t"); [[ $new ]] && swap[$t]=1; fi
  return 0
}
_owl_allow_copy() { # cp -b -f with one name twice copies the file to the name of its backup
  if [[ -d $2 ]]; then _owl_fails "$2 is a folder, so cp will refuse"; return 1; fi
  [[ -L $2 || $hard$sym ]] && { why="$2 is not covered yet as a backup"; return 1; }
  _owl_may r "$1" || { why="you may not read $1"; return 1; }
  if [[ -e $2 ]]; then over+=("$2"); else make+=("$2"); fi
}
_owl_linkable() { # file folder never : may a second name for the file be made there?
  local a b u f=$1; [[ $3 || ! -L $1 ]] || f=$(realpath -- "$1")
  b=$2; while [[ ! -d $b && $b == */* ]]; do b=${b%/*}; done; [[ -d ${b:-/} ]] || b=.
  [[ $mounted ]] || { _owl_load rm && _owl_mounts && mounted=" ${mounts[*]} "; }
  a=.; [[ $f == */* ]] && a=${f%/*}/
  for u in "$a" "${b:-/}"; do [[ ${device[$u]} ]] || device[$u]=$(stat -L -c %d -- "$u"); done     # files of one folder are on one disk
  a=${device[$a]} b=${device[${b:-/}]}
  if [[ $mounted == *"/${f##*/} "* ]]; then a=$(stat -c %d -- "$f"); fi                          # unless one is attached by itself
  if [[ -L $f ]]; then u=$(stat -c %u -- "$f"); elif _owl_owns "$f"; then u=$me; else u=; fi
  [[ $a == "$b" ]] || { _owl_anew_fails "$1 is on another disk, so it cannot get a second name there"; return 1; }
  if (( me )) && [[ $u != "$me" ]]; then
    ! _owl_may rw "$f" || [[ -L $f || ! -f $f || -u $f || ( -g $f && -x $f ) ]] && { why="$1 belongs to someone else, and Linux may not let you link to it"; return 1; }
  fi
  return 0
}
_owl_anew_fails() { if [[ $anew && $there && ! $bak ]]; then why=$1; else _owl_fails "$1"; fi; }
_owl_same_copy() { # 0: cp goes on, 1: it stops, because s and t are the same file, 2: there is nothing left to do
  local sl= tl= one=; [[ -L $s ]] && sl=1; [[ -L $t ]] && tl=1
  [[ $s -ef $t || ( $sl && $tl ) ]] || return 0
  _owl_once "$s" "$t" || return 1; (( ${#reply[@]} == 1 )) && one=1
  if [[ ! $link && ! $s -ef $t ]]; then return 0; fi
  [[ $hard && ( ! $tl && ! $link || $link && $one ) ]] && return 2
  [[ $link && $tl ]] && return ${one:-0}
  if [[ $lst && $tl ]]; then [[ $one ]] && { why="$s would be replaced by itself"; return 1; }; return 0; fi
  if [[ $bak ]]; then [[ ! $one && ( ! $sl || $link ) ]]; return; fi
  [[ $anew && ! $sl && ! $one && ! $dir ]] && return 0
  [[ $hard && $link ]] && return 2
  return 1
}
_owl_tree() { # a folder with everything in it. s, t and the rest come from _owl_put
  local walk= x plain= intree=1
  real=$(realpath -m -- "$s"); p=$(realpath -m -- "$t")
  if [[ "$p/" == "$real"/* && ! ( -L $t && ! $td ) ]]; then why="this copies a folder into itself"; return 1; fi
  [[ $never || ( $deref == named && ! $inside ) ]] || walk=-L
  if [[ $td && $real/ == "${p%/}"/* ]]; then x=${real#"${p%/}"/}; [[ -e $s/${x%%/*} || -L $s/${x%%/*} ]] && { why="$s has something in it that lands on the way to $s"; return 1; }; fi
  p=$s; [[ $p == -* ]] && p=./$p
  if [[ $walk ]]; then
    [[ $(find -L "${p/#-/./-}" -xtype l -type d -print -quit 2>/dev/null) ]] && { why="$s has links to other folders in it"; return 1; }
  elif [[ -L ${p%"${p##*[!/]}"} ]]; then p=${p%"${p##*[!/]}"}/; fi            # find goes into the folder behind a link only with a slash
  _owl_under "$p"
  [[ $hard ]] && { f=.; [[ $t == */* ]] && f=${t%/*}/; [[ $(stat -c %d -- "$p") == $(stat -c %d -- "$f") ]] || { why="$s is on another disk, so its files cannot get a second name there"; return 1; }; }
  if [[ $new && $there ]]; then _owl_backup "$t" || return; there= td=; fi
  [[ $keep$bak$sym$hard$anew$hollow || $newer && $mode ]] || plain=1
  if [[ $newer && $mode && ! $keep$bak$sym$hard$anew$hollow && -d $t ]] && _owl_exact "$t/"; then plain=1; fi
  for f in "${found[@]}"; do
    [[ $skip && $f == "$skip"/* ]] && continue
    d=${f#"$p"} x=${kind[$f]}; [[ $d == /* ]] && d=${d#"${d%%[!/]*}"}
    if [[ $x == f && $d && ! $there$sym$hard ]]; then                      # most names: the same as below, only faster
      _owl_may r "$f" || { why="you may not read $f"; return 1; }
      make+=("${t%/}/$d"); continue
    fi
    if [[ $d && $x == d && ${copied[$real/$d]} ]]; then                     # cp copies a folder it was given by name only once
      _owl_fails "$f was already copied to ${copied[$real/$d]}, so cp refuses to copy it again"; skip=$f; continue
    fi
    [[ $d ]] && d=${t%/}/$d || d=$t
    if [[ $x == d ]]; then
      _owl_may rx "$f" || { why="you may not read $f"; return 1; }
      if [[ ! $there || ! -e $d && ! -L $d ]]; then make+=("$d"); kind[$d]=d
      elif [[ ! -d $d || ( -L $d && ! $follow && $d != "$t" ) ]]; then _owl_fails "$d is in the way of a folder, so $verb leaves that out"; skip=$f
      elif (( me )) && [[ $mode$dates ]] && ! _owl_owns "$d"; then foreign=$d; fi
    elif [[ $plain && $x == f && -f $d && ! -L $d && ! $f -ef $d && ! ( $links && $as ) ]] && { [[ ! $links ]] || _owl_may w "${d%/*}"; } && _owl_may w "$d" && _owl_may r "$f"; then
      if [[ $newer && ! $f -nt $d ]]; then _owl_leaves "$d"; else over+=("$d") asks=${inter:-$asks}; fi      # the same as _owl_put, only faster
    elif [[ $x == f && $sym$hard && ! -e $d && ! -L $d ]] && { [[ $sym && $f == /* ]] || { [[ $hard ]] && _owl_owns "$f"; }; }; then
      make+=("$d"); [[ $sym ]] && kind[$d]=l
    elif [[ $x == [fl] && ! $sym$hard && ( ! $there || ! -e $d && ! -L $d ) ]]; then    # nothing is in the way
      if [[ $x == l && $walk ]]; then _owl_fails "$f is a broken link, so $verb cannot copy it"; continue; fi
      if [[ $x == l ]]; then kind[$d]=l; elif ! _owl_may r "$f"; then why="you may not read $f"; return 1; fi
      make+=("$d")
    else
      [[ $x == l && $sym && ! $never && ! -e $f ]] || [[ $x == [fl] ]] || { why="$f is not a normal file"; return 1; }
      _owl_put "$f" "$d" 1 || { [[ $why ]] && return 1; }
    fi
  done
  copied[$real]=$t
  return 0
}
_owl_mv() {
  needs=folder; local lead= compare= copy_contents= mounted= mounts=()
  _owl_getopt 'b/backup:: f/force i/interactive n/no-clobber S:/suffix: t:/target-directory: T/no-target-directory u/update:: v/verbose Z/context
    /debug /exchange /no-copy /strip-trailing-slashes' "$@" && _owl_place mv
}
_owl_mv_allowed() {
  local p d i
  for (( i = n[4]; i < ${#moved[@]}; i += 2 )); do                       # a folder that changes place must itself be writable
    p=${moved[i]} d=${moved[i+1]}; p=${p%"${p##*[!/]}"} d=${d%"${d##*[!/]}"}; [[ $p == */* ]] || p=./$p; [[ $d == */* ]] || d=./$d
    [[ -d $p && ! -L $p && ! ${p%/*}/ -ef ${d%/*}/ ]] && ! _owl_may w "$p" && { why="you may not move ${p#./}, because it is read-only"; return; }
  done
  _owl_has f force || for p in "${over[@]:n[1]}"; do _owl_may w "$p" || { note+=("$p is read-only, so mv will ask first"); break; }; done
}
END_OF_THIS_PART
cat > "$1/pkexec.bash" <<'END_OF_THIS_PART' || return
# pkexec: runs a command as root, or as another user, in that user's home folder
# kind: 5
# options: --disable-internal-agent, --help, --user root, --version
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ pkexec mkdir /new-folder
#   creates 1 folder: /new-folder
#   pkexec runs this in /root
#   $ pkexec rm a.log
#   no preview: pkexec runs this in /root, and you may not look in there
#   $ pkexec rm -r old
#   no preview: pkexec runs this in /root, and you may not look in there
#   $ pkexec bash -c 'mkdir /new-folder'
#   creates 1 folder: /new-folder
#   pkexec runs this in /root
#   $ pkexec bash -c 'mkdir new'
#   no preview: pkexec runs this in /root, and you may not look in there
#   $ pkexec --user nosuchuser rm a.log
#   there is no user nosuchuser
#   $ pkexec
#   opens a shell as root, and what you type in there decides what changes
#   $ pkexec export x=1
#   pkexec runs this in /root
#   export is built into bash, so pkexec cannot run it
#   $ pkexec apt install x
#   no preview for apt yet
#   pkexec runs this in /root
#   $ pkexec cat a.log
#   pkexec runs this in /root

_owl_pkexec() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  _owl_lead +u: 'version/V help/H disable-internal-agent/d keep-cwd/k user/u:' || { _owl_ended; return; }
  [[ $opts == *[VH]* ]] && { ended=ok rest=(); return 0; }
  if [[ $opts == *k* ]] && ! command grep -qs keep-cwd -- "$(type -P pkexec)"; then _owl_fails "pkexec here is too old for --keep-cwd"; _owl_ended; return; fi
  user=${val[u]-root}; [[ $opts == *k* ]] || goes=home
  return 0
}
END_OF_THIS_PART
cat > "$1/pkill.bash" <<'END_OF_THIS_PART' || return
# pkill: stops programs by their name
# kind: 3
# options: -f, -x, -9, -KILL, -15, -TERM
# declined: another-name, -HUP, -u root, -n, -o, -P 1, -t pts/0, -e, -i, --signal=9, --exact, --full
# folder: true
# examples:
#   $ pkill no-such-program
#   no process matches no-such-program
#   $ pkill -x no-such-program
#   no process matches no-such-program
#   $ pkill -9 no-such-program
#   no process matches no-such-program
#   $ pkill -u root no-such-program
#   no preview: -u is not covered yet
#   $ pkill $(cat name)
#   no preview: $(cat name) is only known once it runs

_owl_pkill() {
  (( $# )) || { last=fail; return; }; _owl_words "$@" || return
  [[ $as ]] && { why="$cmd reaches only what belongs to $login, and that is not covered yet"; return; }
  local o=() l f; type -P pgrep >/dev/null || { why="this needs pgrep, from the procps package"; return; }
  for f in "${flags[@]}"; do case $f in -f) o+=(-f) ;; -x) o+=(-x) ;; -9 | -KILL | -TERM | -15) ;; *) why="$f is not covered yet"; return ;; esac; done
  (( ${#args[@]} )) || return; (( ${#args[@]} == 1 )) || { why="more than one name is not covered yet"; return; }
  [[ $cmd == killall ]] && o=(-x)
  readarray -t l < <(pgrep -l "${o[@]}" -- "${args[0]}" 2>/dev/null); l=("${l[@]#* }")
  if (( ${#l[@]} )); then warn+=("stops ${#l[@]} process$( (( ${#l[@]} > 1 )) && echo es): ${l[*]:0:6}"); else _owl_fails "no process matches ${args[0]}"; fi
}
END_OF_THIS_PART
cat > "$1/rm.bash" <<'END_OF_THIS_PART' || return
# rm: deletes files and folders
# kind: 1
# options: -f, -i, -I, -r, -R, -d, -v, --force, --recursive, --interactive, --interactive=always, --interactive=once,
#     --interactive=never, --interactive=no, --recurs, --dir, --verbose, --one-file-system, --preserve-root, --preserve-root=all, --no-preserve-root
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/empty; echo x > 'my file'; ln -s old link; mkdir -m 0 closed
# examples:
#   $ rm a.log
#   deletes 1 file (10 B): a.log
#   $ rm a.log b.log nofile
#   deletes 2 files (21 B): a.log  b.log
#   nofile does not exist
#   $ rm old
#   old is a folder, so rm skips it without -r
#   $ rm -r old/empty
#   deletes 1 folder: old/empty
#   $ rm -d old
#   old is not empty, so rm refuses it
#   $ rm 'my file'
#   deletes 1 file (2 B): my file
#   $ rm *.txt
#   nothing matches *.txt
#   $ rm -i a.log
#   deletes 1 file (10 B): a.log
#   it will ask before deleting
#   $ rm -rf /
#   this is your entire system
#   rm refuses to delete / itself
#   $ rm -rf $nothing/
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ rm -- -odd
#   -odd does not exist
#   $ rm -r old b.log
#   deletes 1 file and 2 folders (11 B): old  old/empty  b.log
#   $ rm link
#   deletes 1 file (3 B): link
#   $ rm -r link/
#   deletes 1 folder: link/empty
#   link is a link: with a slash at the end, rm empties its folder and keeps the link
#   $ rm old/../a.log
#   deletes 1 file (10 B): old/../a.log
#   $ rm *.log
#   deletes 2 files (21 B): a.log  b.log
#   $ sudo bash -c 'cd old && rm -r empty; rm ../b.log'
#   deletes 1 file and 1 folder (11 B): old/empty  old/../b.log
#   each part is judged on your files as they are now
#   $ sudo bash -c 'rm -rf "$nothing/"'
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ sudo rm -r closed
#   deletes at least 1 folder: closed
#   this runs with sudo, so there may be more than I can see
#   $ sudo rm a.log > /etc/new
#   you may not write to /etc/new, and sudo does not cover the > part, so rm will not run
#   $ rm -r closed
#   no preview: you may not look inside closed
#   $ rm -r .
#   rm refuses to delete .
#   $ rm $(ls)
#   no preview: $(ls) is only known once it runs

_owl_rm() {
  _owl_getopt 'd/dir f/force i/ I/ /interactive:: /one-file-system /no-preserve-root /preserve-root:: rR/recursive v/verbose' "$@" || return
  local apart= mounts=() p l here odd= lap= rec= stay= sys=() todo=() ask= force= at=0 keys=() late=() real=(); local -A gone=() dirs=()
  _owl_has '[rR]' recursive && rec=1
  for p in "${flags[@]}"; do                                             # the last of -f, -i and -I decides
    case $p in
      -i | --interactive) ask=all force= ;; -I) ask=once force= ;; --force) ask= force=1 ;;
      --interactive=*)
        _owl_pick --interactive "${p#*=}" 'never|no|none' once 'always|yes' || return
        case ${reply[0]} in never) ask=never ;; once) ask=once force= ;; *) ask=all force= ;; esac ;;
      --preserve-root=*) [[ ${p#*=} == all ]] || { _owl_fails "rm stops with an error: --preserve-root can only be 'all'"; return; }; apart=1 ;;
      --no-preserve-root) [[ "$*" == *--no-preserve-root* ]] || { _owl_fails "rm wants --no-preserve-root written out in full"; return; } ;;
    esac
  done
  (( ${#args[@]} )) || [[ $force ]] || last=fail
  here=$(builtin pwd -P)
  for p in "${args[@]}"; do
    [[ $force && -d $p && ${todo[0]} ]] && late+=("$p")
    if [[ $p =~ ^/+$ ]]; then
      warn+=("this is your entire system") grave+=("this is your entire system")
      if [[ ! $rec ]]; then _owl_fails "$p is a folder, so rm skips it without -r"
      elif [[ "${flags[*]}" =~ .*(--no-preserve-root|--preserve-root) && ${BASH_REMATCH[1]} == --no* ]]; then todo+=("$p")
      else _owl_fails "rm refuses to delete $p itself"; fi
      continue
    fi
    l=${p%"${p##*[!/]}"}
    [[ -d $p && ! $rec && $force && ( $l == @(.|*/.) || ( $p == */ && -L $l ) ) ]] && _owl_has d dir && { why="$p with -d and -f ends differently in different versions of rm"; return; }
    [[ -e $p && $force && $l == *[!./]*/@(.|..) ]] && for l in "${todo[@]}"; do [[ -d $l ]] && { why="$p may be gone by then, and rm refuses it only if it is still there"; return; }; done
    [[ -e $p ]] && case ${p%"${p##*[!/]}"} in . | .. | */. | */..) _owl_fails "rm refuses to delete $p"; continue ;; esac
    if [[ -d $p && ! -L $p ]]; then                                      # link/ too: rm empties its folder and keeps the link
      if [[ $rec ]]; then
        [[ -n $HOME && $p -ef $HOME ]] && { warn+=("this is your whole home folder"); grave+=("this is your whole home folder"); }
        [[ $p =~ ^/+[^/]+/*$ ]] && { sys+=("$p"); top+=("$p"); }
        todo+=("$p")
      elif _owl_has d dir; then if _owl_empties "$p"; then todo+=("$p"); else _owl_fails "$p is not empty, so rm refuses it"; fi
      else _owl_fails "$p is a folder, so rm skips it without -r"; fi
    elif [[ -e $p || -L $p ]]; then todo+=("$p")
    elif [[ ! $force ]]; then _owl_missing "$p"
    elif _owl_hidden "$p"; then return; fi
  done
  if [[ ! $rec && ${late[0]} ]]; then                                    # rm -f link link/: the folder is refused only if it is still there
    for l in "${todo[@]}"; do [[ -d $l || -L $l ]] && odd=1; done
    [[ $odd ]] && { _owl_real "${late[@]}"; for p in "${!late[@]}"; do
      _owl_plain "${late[p]}" "${real[p]}" || { why="${late[p]} goes through a link or .., and what comes before it may be gone by then"; return; }; done; }
    odd=
  fi
  for p in "${todo[@]}"; do l=${p%"${p##*[!/]}"}; [[ $p == */ && -L $l ]] && stay=$l; done
  [[ $stay ]] && (( ${#args[@]} > 1 )) && { why="$stay is a link with a slash at the end, next to other names"; return; }
  [[ $rec ]] || flat=1; _owl_under "${todo[@]}"; flat=
  if [[ $stay ]]; then
    _owl_may rwx "$stay/" || { why="you may not change what is in $stay"; return; }
    found=("${found[@]:1}"); note+=("$stay is a link: with a slash at the end, rm empties its folder and keeps the link")
    [[ $force ]] || last=fail
  elif (( ${#todo[@]} > 1 )); then
    _owl_once "${todo[@]}" || return
    local -A all=(); (( ${#reply[@]} < ${#todo[@]} )) && lap=1; for p in "${keys[@]}"; do all[${p:-/}]=1; done; [[ ${all[/]} ]] && lap=1
    at=0; gone=(); for p in "${keys[@]}"; do      # deleted already, so rm reports an error
      l=${todo[at++]}; [[ $odd ]] && ! _owl_plain "$l" "$p" && { why="$l goes through a link or .., and what comes before it may be gone by then"; return; }
      [[ -d ${todo[at-1]} || -L ${todo[at-1]} ]] && odd=1
      [[ ${gone[/]} && ! $force ]] && last=fail
      l=${p:-/}; while [[ $p ]]; do
        [[ ${gone[$p]} && ! $force ]] && last=fail; [[ $rec ]] || break
        p=${p%/*}; [[ $p && ${all[$p]} ]] && lap=1
      done; gone[$l]=1
    done
    [[ $lap ]] && { _owl_once "${found[@]}" || return; found=("${reply[@]}"); }
  fi
  (( ${#sys[@]} )) && warn+=("includes top-level system folders: ${sys[*]:0:6}")
  (( ${#todo[@]} )) && { _owl_mounts; _owl_rm_mounts || return; }
  del+=("${found[@]}")
  p=                                                                     # questions come first: only three notes fit on screen
  if [[ $ask == once ]]; then [[ $rec || ${#args[@]} -gt 3 ]] && (( ${#args[@]} )) && p="it will ask once before deleting" asks=1
  elif [[ $ask == all ]] && (( ${#todo[@]} )); then p="it will ask before deleting"; fi
  [[ $p ]] && note=("${note[@]:0:n[6]}" "$p" "${note[@]:n[6]}")
  [[ $names ]] && _owl_has d dir && { why="more than 1500 names are too many to check with -d"; return; }
  [[ $names ]] && { more=1 last=maybe; note+=("these are more than 1500 names, and only the first ones were looked at"); }
  [[ $force || $ask == @(all|never) ]] || asks=${asks:-0}                   # then it still asks about read-only files
}
_owl_mounts() { # where disks and other folders are attached, into mounts
  local p
  while read -r _ _ _ _ p _; do [[ $p != / ]] && { printf -v p %b "$p"; mounts+=("$p"); }; done < /proc/self/mountinfo
} 2>/dev/null
_owl_mounted() { # path : is a disk, folder or file attached right there? After _owl_mounts
  local p=${1%"${1##*[!/]}"}; [[ " ${mounts[*]} " == *"/${p##*/} "* && ! -L $p && " ${mounts[*]} " == *" $(realpath -- "$p") "* ]]
}
_owl_rm_mounts() { # rm empties a folder where a disk is attached, but the folder itself stays, and so do the ones around it
  local i m p q f dev left=() held=() lost=() skips=() rest old= more_than_one; local -A stays=() bare=() names=()
  for p in "${mounts[@]}"; do names[/${p##*/}]=1; done                       # a single file can be attached too, as /etc/hosts is in a container
  for p in "${todo[@]}"; do p=${p%"${p##*[!/]}"}; [[ -d $p || ${names[/${p##*/}]} ]] && break; p=; done
  [[ $p ]] || return 0
  _owl_once "${todo[@]}" || return
  for i in "${!todo[@]}"; do
    p=${todo[i]%"${todo[i]##*[!/]}"}; [[ ( -d ${todo[i]} || ${names[/${p##*/}]} ) && ! -L $p && ${todo[i]} =~ [^/] ]] || continue
    for m in "${mounts[@]}"; do
      [[ $m == "${keys[i]}" || $m == "${keys[i]}"/* ]] || continue
      [[ $apart ]] && { why="--preserve-root=all with attached disks is not covered yet"; return 1; }
      rest=${m#"${keys[i]}"} rest=${rest#/} last=fail; f=${todo[i]}; [[ $f == */ ]] || f+=/; q=$f$rest; [[ $rest ]] || q=$p      # as find writes it
      held+=("$q"); [[ -d $q ]] && _owl_empty "$q" && bare[$i/$q]=$rest
      if _owl_has '' one-file-system && [[ $rest && $(stat -c %d -- "$q") != $(stat -c %d -- "$p") ]]; then
        for dev in "${found[@]}"; do [[ $dev == "$q"/* ]] && stays[$dev]=1; done
      elif [[ $rest && -d $q ]]; then lost+=("$q"); fi
      while [[ $rest ]]; do stays[$f$rest]=1; [[ $rest == */* ]] || break; rest=${rest%/*}; done
      stays[${todo[i]}]=1
    done
  done
  (( ${#bare[@]} )) && { _owl_rm_skips || return; }
  (( ${#stays[@]} )) || return 0
  (( ${#lost[@]} )) && { _owl_list "${lost[@]}"; warn+=("what is on the disk${more_than_one:+s} attached at $f goes too"); }
  _owl_list "${held[@]}"; if [[ $more_than_one ]]; then note+=("disks or folders are attached at $f, so these stay"); elif [[ -d ${held[0]} ]]; then note+=("$f is where a disk or folder is attached, so it stays"); else note+=("$f is attached from somewhere else, so it stays"); fi
  for f in "${found[@]}"; do [[ ${stays[$f]} ]] || left+=("$f"); done; found=("${left[@]}")
}
_owl_rm_skips() { # before 9.0, rm had a bug: when it can't delete an empty folder, it leaves out the file that comes next
  local release d k was n t
  read -r release < <(LC_ALL=C command rm --version 2>/dev/null); [[ $release == *" "[1-8].* ]] || return 0
  for k in "${!bare[@]}"; do
    i=${k%%/*} q=${k#*/}
    if [[ ! ${bare[$k]} ]]; then
      for (( n = 0; n < ${#args[@]}; n++ )); do [[ ${args[n]} == "${todo[i]}" ]] && break; done; f=${args[n+1]}
      (( n + 1 >= ${#args[@]} )) || [[ -d $f && ! -L $f ]] || { why="this version of rm has a bug: it may leave out $f, because it cannot delete $q"; return 1; }
      continue
    fi
    d=${q%/*}/ was=; [[ $rec ]] || continue
    while IFS=$'\t' read -r -d '' t f; do                                  # in the order in which rm meets them
      if [[ $was ]]; then was=; [[ $t == d ]] || { stays[$d$f]=1; skips+=("$d$f"); }
      elif [[ ${bare[$i/$d$f]+x} ]]; then was=1; fi
    done < <(find "${d/#-/./-}" -mindepth 1 -maxdepth 1 -printf '%y\t%f\0' 2>/dev/null)
  done
  (( ${#skips[@]} )) || return 0
  t=(); for p in "${skips[@]}"; do
    n=0 f=$(realpath -m -- "${p%/*}")/${p##*/}; for d in "${keys[@]}"; do [[ $f == "$d" || $f == "$d"/* ]] && (( n++ )); done
    (( n > 1 )) && { why="$p comes up twice, and this version of rm has a bug and may leave it out"; return 1; }
    [[ $f == /@(dev|proc|sys)/* ]] || t+=("$p")                          # what the kernel puts there is no file to miss
  done
  (( ${#t[@]} )) || return 0
  _owl_list "${t[@]}"; note+=("this version of rm has a bug and leaves out $f, next to an attached disk")
}
_owl_list() { # names : the first three and how many more, into f. The caller's more_than_one says if there are several
  local p l=(); local -A once=(); for p in "$@"; do [[ ${once[$p]} ]] || l+=("$p"); once[$p]=1; done
  printf -v f '%s, ' "${l[@]:0:3}"; f=${f%, }; more_than_one=${l[1]:+1}; (( ${#l[@]} > 3 )) && f+=" and $(( ${#l[@]} - 3 )) more"; return 0
}
_owl_empties() { # folder : is it empty once the names in todo are gone? rm works through its names in order
  local q d same=(); _owl_listed "$1" || return
  while (( at < ${#todo[@]} )); do
    q=${todo[at++]}; q=${q%"${q##*[!/]}"}; [[ $q == */* ]] || q=./$q
    d=${q%/*}; d=${d:-/}; dirs[$d]=1 gone[$d/${q##*/}]=1
  done
  for d in "${!dirs[@]}"; do [[ $d -ef $1 ]] && same+=("$d"); done
  (( ${#same[@]} )) || { _owl_empty "$1"; return; }
  while IFS= read -r -d '' q; do
    for d in "${same[@]}"; do [[ ${gone[$d/$q]} ]] && continue 2; done; return 1
  done < <(find "${1/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null || printf '/\0')
}
_owl_rm_allowed() { # will rm ask about read-only files?
  local p d i ro=()
  for p in "${del[@]:n[0]}"; do
    [[ ${kind[$p]} == l ]] && continue
    [[ ${kind[$p]} == d ]] && ! { _owl_may r "$p" && { [[ -r $p ]] || _owl_may x "$p"; }; } && ! _owl_kernels "$p" && { why="you may not look inside ${p#./}"; return; }
    [[ ${kind[$p]} == d && ! -r $p ]] && ! _owl_may wx "$p" && { why="you may not change what is in ${p#./}"; return; }     # they see what is in it, and bashowl doesn't
    _owl_may w "$p" || ro+=("${p#./}")
  done
  [[ $asks ]] && (( ${#ro[@]} || more )) || return 0
  if [[ $stdin ]]; then                                                  # rm asks only when its input is a terminal
    _owl_expand "$stdin" || return; [[ ${reply[0]} == /dev/@(tty*|pts/*|stdin|console) ]] || return 0
  fi
  i=$(( ${#ro[@]} - 1 )); d="${ro[0]} is read-only, so rm will ask about it"
  if (( i < 0 )); then d="rm will also ask about read-only files, if there are any among the rest"
  elif (( more )); then d="${ro[0]} and maybe others are read-only, so rm will ask about each"
  elif (( i )); then d="${ro[0]} and $i more are read-only, so rm will ask about each"; fi
  note=("${note[@]:0:n[6]+asks}" "$d" "${note[@]:n[6]+asks}")
}
END_OF_THIS_PART
cat > "$1/rmdir.bash" <<'END_OF_THIS_PART' || return
# rmdir: deletes empty folders
# kind: 1
# options: -p, -v, --ignore-fail-on-non-empty, --parents, --verbose
# declined: --p
# folder: mkdir -p empty a/b/c full 'my folder'; echo x > full/a.log; ln -s empty link
# examples:
#   $ rmdir empty
#   deletes 1 folder: empty
#   $ rmdir 'my folder'
#   deletes 1 folder: my folder
#   $ rmdir a/b/c a/b
#   deletes 2 folders: a/b/c  a/b
#   $ rmdir -p a/b/c
#   deletes 3 folders: a/b/c  a/b  a
#   $ rmdir a
#   a is not empty, so rmdir refuses it
#   $ rmdir full
#   full is not empty, so rmdir refuses it
#   $ rmdir --ignore-fail-on-non-empty full empty
#   deletes 1 folder: empty
#   full is not empty, so it stays
#   $ rmdir full/a.log
#   full/a.log is a file, so rmdir refuses it
#   $ rmdir link
#   link is a link, so rmdir refuses it
#   $ rmdir nofolder
#   nofolder does not exist
#   $ rmdir empty/.
#   rmdir cannot delete empty/.
#   $ rmdir no*
#   nothing matches no*

_owl_rmdir() {
  _owl_getopt '/ignore-fail-on-non-empty p/parents /path v/verbose' "$@" || return
  local p l k here odd keep= parents= mounts=() keys=(); local -A gone=()
  _owl_has '' ignore-fail-on-non-empty && keep=1
  _owl_has '' parents || _owl_has '' path && parents=1
  (( ${#args[@]} )) || { last=fail; return; }
  _owl_load rm && _owl_mounts; here=$(builtin pwd -P)
  for p in "${args[@]}"; do
    while :; do
      l=${p%"${p##*[!/]}"}; [[ $p == /* && ! $l ]] && { _owl_fails "rmdir cannot delete /"; break; }
      [[ -e $p || -L $p ]] || { _owl_missing "$p"; break; }
      [[ -L $l ]] && { _owl_fails "$l is a link, so rmdir refuses it"; break; }
      [[ -d $p ]] || { _owl_fails "$p is a file, so rmdir refuses it"; break; }
      case $l in . | */.) _owl_fails "rmdir cannot delete $p"; break ;; .. | */..) [[ $odd ]] && { why="$p may be gone by then"; return; }; _owl_rmdir_full "$p"; break ;; esac
      _owl_once "$p" || return; k=${keys[0]}
      [[ $odd ]] && ! _owl_plain "$p" "$k" && { why="$p goes through a link or .., and what comes before it may be gone by then"; return; }
      [[ ${gone[$k]} ]] && { _owl_fails "$l is gone by then"; break; }
      [[ " ${mounts[*]} " == *" $k "* ]] && { _owl_fails "$l is where a disk is attached, so rmdir cannot delete it"; break; }
      _owl_listed "$p" || return
      _owl_rmdir_left "$p" "$k" && { _owl_rmdir_full "$l"; break; }
      gone[$k]=1 odd=1 del+=("$l") kind[$l]=d
      [[ $parents && $l == */* ]] || break
      p=${l%/*}; p=${p%"${p##*[!/]}"}; p=${p:-/}
    done
    [[ $why ]] && return
  done
}
_owl_rmdir_left() { # folder key : is anything left in it, once the ones before are gone?
  local f
  while IFS= read -r -d '' f; do [[ ${gone[${2%/}/$f]} ]] || return 0; done < <(find "${1/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null)
  return 1
}
_owl_rmdir_full() { if [[ $keep ]]; then note+=("$1 is not empty, so it stays"); else _owl_fails "$1 is not empty, so rmdir refuses it"; fi; }
END_OF_THIS_PART
cat > "$1/run0.bash" <<'END_OF_THIS_PART' || return
# run0: asks systemd to run a command as root, or as another user
# kind: 5
# options: --background=41, --description=x, --help, --nice=5, --no-ask-password, --pipe, --pty, --setenv=x=1, --unit=x, --user=root, -u root, -D ., --chdir=., --version
# declined: -g root, --group=root, --property=x=1, --machine=x, -i, --via-shell
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ run0 mkdir /new-folder
#   creates 1 folder: /new-folder
#   $ run0 rm a.log
#   deletes 1 file (10 B): a.log
#   $ run0 -D old rm a.log
#   deletes 1 file (2 B): old/a.log
#   run0 runs this in old
#   $ run0 --chdir=old bash -c 'rm a.log; mkdir new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 folder: old/new
#   run0 runs this in old
#   each part is judged on your files as they are now
#   $ run0 -u nosuchuser rm a.log
#   there is no user nosuchuser
#   $ run0
#   opens a shell as root, and what you type in there decides what changes
#   $ run0 cat a.log
#   $ run0 rm nofile
#   nofile does not exist
#   $ run0 -g root rm a.log
#   no preview: an option of run0 here is not covered yet
#   $ run0 rm a.log > /etc/new
#   you may not write to /etc/new, and run0 does not cover the > part, so rm will not run

_owl_run0() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  type -P run0 >/dev/null || { _owl_fails "there is no run0 on this computer"; _owl_ended; return; }
  _owl_lead +D:u:g:hViMkKv 'user/u: group/g: chdir/D: unit/n: description/n: nice/n: setenv/E: background/n: no-ask-password/n pty/n pipe/n pty-late/n help/h version/V property/x: slice/n: slice-inherit/n machine/M:
    via-shell/i shell-prompt-prefix/n: lightweight/n: area/M: empower/M reset-timestamp/k remove-timestamp/K validate/v' || { _owl_ended; return; }
  [[ $opts == *[hV]* ]] && { ended=ok rest=(); return 0; }
  w=${opts//[!giMxkKv]/}; [[ $w ]] && { why="an option of run0 here is not covered yet"; return 1; }
  [[ $opts == *E* ]] && fresh=2; user=${val[u]-root}; _owl_user "$user" || { _owl_ended; return; }; [[ $uid != 0 ]] && goes=home; [[ $opts == *D* ]] && goes=${val[D]}
  return 0
}
END_OF_THIS_PART
cat > "$1/runuser.bash" <<'END_OF_THIS_PART' || return
# runuser: what su does, for root alone, and with -u a command without a shell
# kind: 5
# options: -l, -u root
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ runuser -u root rm a.log
#   only root may use runuser
#   $ runuser -c 'rm a.log'
#   only root may use runuser

_owl_runuser() { _owl_load su && _owl_su; }
END_OF_THIS_PART
cat > "$1/sed.bash" <<'END_OF_THIS_PART' || return
# sed: changes text, and with -i the files themselves
# kind: 1
# options: -i, -i.bak, -n, -E, -r, -s, -u, -z, -b, -l 5, -e s/x/y/, --in-place, --in-place=.bak, --expression s/x/y/, --expression=s/x/y/,
#     --quiet, --silent, --regexp-extended, --separate, --unbuffered, --null-data, --zero-terminated, --binary, --line-length=5,
#     --posix, --debug, --follow-symlinks, --sandbox, --help, --version
# declined: -f /dev/stdin, --file=-
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; printf 'port=80\nhost=old\n' > app.conf; echo s/GET/PUT/ > put.sed
# examples:
#   $ sed -i s/old/new/ app.conf
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i s/GET/PUT/ a.log b.log
#   changes 2 lines in 2 files: a.log b.log
#     - GET / 200
#     + PUT / 200
#   $ sed -i.bak s/old/new/ app.conf
#   keeps the old app.conf as app.conf.bak
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i'old/*' s/old/new/ app.conf
#   keeps the old app.conf as old/app.conf
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i -f put.sed a.log
#   changes 1 line in 1 file: a.log
#     - GET / 200
#     + PUT / 200
#   $ sed -i 1d app.conf
#   changes 1 line in 1 file: app.conf
#     - port=80
#   $ sed -i -n s/old/new/ app.conf
#   empties 1 file (17 B): app.conf
#   $ sed -i s/nothing/x/ app.conf
#   $ sed s/old/new/ app.conf
#   $ sed -n '/404/w found.txt' b.log
#   creates 1 file: found.txt
#   $ sed -n 'w a.log' a.log
#   a.log is emptied before sed reads it
#   overwrites 1 file (10 B): a.log
#   $ sed -i '1r put.sed' a.log
#   changes 1 line in 1 file: a.log
#     + s/GET/PUT/
#   $ sed -i s/a/b/ nofile
#   nofile does not exist
#   $ sed -i s/a/b/ old
#   old is not a regular file, so sed stops there
#   $ sed -i s/a app.conf
#   sed stops with an error: unterminated 's' command
#   $ sed -i s/GET/PUT/ a.log a.log
#   no preview: a.log comes up twice here
#   $ sed -i 1q app.conf b.log
#   changes 1 line in 1 file: app.conf
#     - host=old
#   sed stops at app.conf, so the files after it stay as they are
#   $ sed -i '1e date' a.log
#   no preview: this script runs other programs
#   $ sed -i 'R put.sed' a.log
#   no preview: bashowl cannot read this script, because of R

_owl_sed() {
  (( $# )) || { last=fail; return; }
  local f b d l n i at c s t out err code script= in_place= suffix= boxed= late= copy= follow= posix= runs= quits= odd= folder= ask=() how=() text=() files=() backs=() wrote=() reads=() keys=() real=() mounts=() nl=$'\n'; local -A seen=() is=()
  if ! _owl_getopt 'n/quiet /silent Er/regexp-extended s/separate u/unbuffered z/null-data /zero-terminated b/binary c/copy i::/in-place:: e:/expression: f:/file: l:/line-length: /posix /debug /sandbox /follow-symlinks' "$@"; then
    for f in "${flags[@]}"; do [[ $f == --file=* || $f == --expression=*[wW]* ]] && why="sed may write files before it finds the mistake in its options"; done; return
  fi
  for f in "${flags[@]}"; do                                             # ask has the options we pass on, and how and text the parts of the script
    case $f in
      --in-place*) in_place=1 suffix=; [[ $f == *=* ]] && suffix=${f#*=} ;;
      --copy) copy=1 ;; --binary | --debug) ;;                           # --debug only prints more
      --sandbox) boxed=1; [[ $script ]] && late=1 ;;
      --expression=*) script=1; how+=("${#ask[@]}"); text+=("${f#*=}"); ask+=("$f") ;;
      --file=*)
        script=1 f=${f#*=}; [[ $f == - || -e $f && ! -f $f && ! -d $f ]] && { why="the script comes from ${f/#-/the input}"; return; }
        _owl_read "$f" || (( me == EUID )) || { why="you may not read $f"; return; }
        how+=("${#ask[@]}"); text+=("<$f"); ask+=("--file=$f") ;;
      *) [[ $f == --follow-symlinks ]] && follow=1; [[ $f == --posix ]] && posix=1; ask+=("$f") ;;
    esac
  done
  files=("${args[@]}"); args=()
  if [[ ! $script ]]; then                                               # without -e or -f the first name is the script, read after all options
    (( ${#files[@]} )) || { _owl_fails "sed needs a script"; return; }
    how+=("${#ask[@]}"); text+=("${files[0]}"); ask+=("--expression=${files[0]}"); files=("${files[@]:1}"); late=
  fi
  if [[ $copy ]]; then if [[ $(command sed --help 2>/dev/null) == *--copy* ]]; then why="--copy is not covered yet"; else _owl_fails "sed here does not know --copy"; fi; return; fi
  [[ $in_place && $given =~ \ (LC_[A-Z]*|LANG|LANGUAGE|POSIXLY_CORRECT)\  ]] && { why="${BASH_REMATCH[1]} is set just for this command"; return; }

  # The script itself. With --sandbox sed refuses everything that runs programs or touches files, so reading the script with it is safe
  err=$(LANGUAGE=en command timeout --foreground 1 sed --sandbox "${ask[@]}" 2>&1 >/dev/null </dev/null); code=$?
  (( code >= 124 )) && { why="this script could not be tried out"; return; }
  [[ $err == *sandbox* && $err != *"disabled in sandbox mode"* ]] && { why="bashowl does not know this version of sed"; return; }
  if (( code )) && [[ $err != *"disabled in sandbox mode"* ]]; then
    for s in "${text[@]:0:${#text[@]}-1}"; do [[ $s == \<* || $s == *[wW]* ]] && { why="sed may write files before it finds the mistake in the script"; return; }; done
    err=${err%%"$nl"*}; err=${err#sed: }; [[ $err =~ ^(-e\ expression\ .[0-9]+,\ char|file\ .*\ line)\ [0-9]+:\ (.*) ]] && err=${BASH_REMATCH[2]}; _owl_fails "sed stops with an error: ${err//\`/\'}"; return
  fi
  if (( code )) && [[ $boxed ]]; then
    if [[ $late ]]; then why="--sandbox after a part of the script is not covered yet"; else _owl_fails "--sandbox forbids what this script does with files or programs"; fi; return
  fi
  (( ! code )) && [[ ! $in_place ]] && { _owl_sed_reads; return; }       # it only prints
  c=; (( ${#files[@]} > 1 )) && for i in "${!text[@]}"; do [[ ${text[i]} == *[qQ]* || ${text[i]} == \<* ]] && c=1; done
  if (( code )) || [[ $c ]]; then                                        # so read it ourselves, for the files it names and for q
    for i in "${!text[@]}"; do
      s=${text[i]}
      if [[ $s == \<* ]]; then
        f=${s#<}; (( $(stat -Lc %s -- "$f") <= 20000 )) && ! IFS= read -r -d '' s < "$f" || { why="$f is too long to read"; return; }; s=${s%"$nl"}
      fi
      (( ${#s} <= 20000 )) && _owl_sed_read "$s" && [[ ! $odd ]] || { [[ $runs ]] && why="this script runs other programs"; why=${why:-"bashowl cannot read this script${odd:+, because of $odd}"}; return; }
      ask[how[i]]="--expression=$out"
    done
    [[ $runs ]] && { why="this script runs other programs"; return; }
    command timeout --foreground 1 sed --sandbox "${ask[@]}" </dev/null &>/dev/null; (( $? == 0 || $? == 77 )) || { why="bashowl cannot read this script"; return; }
  fi
  if (( ${#wrote[@]} )); then
    _owl_opens "${wrote[@]}" || return; _owl_real "${wrote[@]}" || return; for f in "${real[@]}"; do is[$f]=w; done
  fi
  if [[ ! $in_place ]]; then
    _owl_sed_reads; args=("${wrote[@]}"); _owl_real "${files[@]:0:60}" || return
    for i in "${!real[@]}"; do [[ ${is[${real[i]}]} && -e ${files[i]} ]] && warn+=("${files[i]} is emptied before sed reads it"); done
    return
  fi

  (( ${#files[@]} )) || { _owl_fails "sed -i needs the name of a file"; return; }
  (( ${#files[@]} > 60 )) && { more=1 last=maybe; files=("${files[@]:0:60}"); }; args=("${files[@]}" "${wrote[@]}"); n=${#files[@]}
  if [[ $suffix ]]; then for f in "${files[@]}"; do                       # a * stands for the whole name, as it was written
    if [[ $suffix == *\** ]]; then [[ $follow && -L $f ]] && { why="a backup name with * for a link is not covered yet"; return; }; backs+=("${suffix//\*/"$f"}")
    elif [[ $follow && -L $f && -e $f ]]; then b=$(realpath -- "$f"); backs+=("${b#"$PWD"/}$suffix")
    else backs+=("$f$suffix"); fi
  done; fi
  _owl_real "${files[@]}" "${wrote[@]}" "${reads[@]}" || return
  for (( i = 0; i < ${#real[@]}; i++ )); do                              # sed would read what it has just written
    f=${real[i]}; (( i < n )) && { [[ ${is[$f]} == w ]] && { why="the script writes to ${files[i]} too"; return; }; (( n > 1 )) && is[$f]=f; [[ $suffix ]] && is[$f$suffix]=f; }
    (( i >= n + ${#wrote[@]} )) && [[ ${is[$f]} ]] && { why="sed reads and changes ${f##*/}"; return; }
  done
  _owl_once "${files[@]}" "${backs[@]}" "${wrote[@]}" "${reads[@]}" || return
  [[ $follow ]] && keys=("${real[@]:0:n}" "${keys[@]:n}")
  for (( i = 0; i < ${#keys[@]}; i++ )); do
    b=${keys[i]}; (( i < n + ${#backs[@]} )) || { [[ ${seen[/$b]} ]] && { why="${b##*/} comes up twice here"; return; }; continue; }
    [[ ${seen[/$b]} ]] && { if (( i < n )); then why="${files[i]} comes up twice here"; else why="${backs[i-n]} comes up twice here"; fi; return; }; seen[/$b]=1
  done

  _owl_load rm && _owl_mounts
  for (( at = 0; at < n; at++ )); do
    f=${files[at]} s=$f
    [[ $follow && ! -e $f ]] && { _owl_hidden "$f" && return; _owl_fails "$f does not exist, so sed stops there"; break; }
    [[ -e $f ]] || { _owl_missing "$f"; [[ $why ]] && return; continue; }
    [[ -f $f ]] || { _owl_fails "$f is not a regular file, so sed stops there"; break; }
    _owl_read "$f"; case $? in 1) _owl_fails "you may not read $f, so sed skips it"; continue ;; 2) why="you may not read $f"; return ;; esac
    [[ $follow && -L $f ]] && { f=$(realpath -- "$f"); f=${f#"$PWD"/}; }
    d=.; [[ $f == */* ]] && d=${f%/*} && d=${d:-/}; _owl_may wx "$d" || { why="you may not change what is in $d"; return; }
    if [[ $suffix ]]; then
      b=${backs[at]} t=.; [[ $b == */* ]] && t=${b%/*} && t=${t:-/}
      if [[ ! -d $t || -d $b ]]; then
        (( me != EUID )) && _owl_hidden "$t" && return
        if [[ -d $b ]]; then err="$b is a folder"; else err="there is no folder $t for the old version"; fi; _owl_fails "$err, so sed stops there"; break
      fi
      _owl_mounted "$b" && { _owl_fails "$b is attached from somewhere else, so sed cannot replace it and stops there"; break; }
      [[ $t == "$d" || $(stat -Lc %d -- "$t") == "$(stat -Lc %d -- "$d")" ]] || { why="$t is on another disk"; return; }
    fi
    _owl_mounted "$f" && { _owl_fails "$f is attached from somewhere else, so sed cannot replace it and stops there"; break; }   # as /etc/hosts in a container
    (( $(stat -Lc %s -- "$f") > 2000000 )) && { why="$f is too big to preview"; return; }
    type -P diff >/dev/null || { why="this needs diff, from the diffutils package"; return; }
    [[ $s == - ]] && s=./-
    readarray -t d < <(ulimit -v 1000000; command timeout --foreground 1 sed --sandbox "${ask[@]}" -- "$s" 2>/dev/null </dev/null | command head -c 9000000 |
      diff --text --old-line-format='<%L' --new-line-format='>%L' --unchanged-line-format= -- "${f/#-/./-}" - 2>/dev/null; printf '%s\n' "$nl${PIPESTATUS[*]}")
    l=(${d[-1]}); unset 'd[-1]'; (( ${#d[@]} )) && [[ ! ${d[-1]} ]] && unset 'd[-1]'
    case ${l[0]} in 124) why="this script takes too long to try out"; return ;; 4 | 12[5-9] | 1[3-9][0-9]) why="this script could not be tried out"; return ;; esac
    (( l[2] < 2 )) || { why="$f could not be compared"; return; }
    if [[ $suffix ]]; then [[ -e $b && ! -L $f && ! -L $b && $f -ef $b ]] || { [[ -e $b || -L $b ]] && over+=("$b") swap[$b]=1; }; back+=("$f" "$b"); fi
    who=; (( me )) && ! _owl_owns "$f" && who=${login:-you} && note+=("$f will belong to $who afterwards, because sed -i writes a new file")
    swap[$f]=1
    if [[ -L $f ]]; then note+=("$f is a link; sed -i replaces it with a real file"); over+=("$f")
    else
      s=; (( ${#d[@]} )) && printf -v s %.1s "${d[@]}"                       # < for each old line, > for each new one
      t=${s//[!<]/} c=${#t} t=; [[ $s == *'>'* ]] && t=1
      if [[ ! $sample ]]; then
        (( c )) && { err=${s%%<*}; old=("${d[${#err}]#<}"); }; [[ $t ]] && { err=${s%%>*}; new=("${d[${#err}]#>}"); }
      fi
      if [[ ! $t ]] && (( c && c == $(LC_ALL=C command grep -ac '' -- "$f") )); then
        [[ $sample ]] || old=() new=(); chg+=("$f") what=empties; _owl_mark
      elif (( ${#d[@]} )); then
        sample=1; chg+=("$f") what='the text of'; _owl_mark; (( lines += c ? c : ${#d[@]} ))
        (( ${#d[@]} == 2 )) && [[ ${d[0]#<} == "${d[1]#>}" ]] && note+=("only the line break at the end of $f changes")
      elif [[ $who ]]; then chg+=("$f") what='the owner of'; _owl_mark; fi
    fi
    if (( l[0] )); then                                                  # q ended it here, for the files after this one too
      if (( l[0] != 77 || ! quits )); then last=fail; elif [[ $last != ok ]]; then last=maybe; fi
      (( at + 1 < n )) && note+=("sed stops at $f, so the files after it stay as they are"); break
    fi
  done
}

_owl_sed_reads() { # without -i: does it end with an error? An exit code of its own after q is only known once it runs
  local f w; for f in "${text[@]}"; do [[ $f == \<* || $f =~ [qQ][[:blank:]]*0*[1-9] ]] && last=maybe; done; [[ $folder ]] && last=maybe
  w=; for f in "${text[@]}"; do [[ $f == \<* || $f == *[qQ]* ]] && w=1; done   # q may end sed before it gets to a missing file
  for f in "${files[@]}"; do
    [[ -e $f || -L $f || $f == */ ]] || (( ! ${#wrote[@]} )) || { _owl_real "$f" || return; [[ ${is[$real]} ]] && continue; }   # w has made it by then
    [[ $f == - || -p $f || -c $f ]] || { [[ -f $f ]] && _owl_may r "$f"; } || { last=fail; [[ $w || -d $f && $f != "${files[0]}" ]] && last=maybe; [[ $last == maybe ]] && break; }
  done                                                                   # and with $, a folder can pass for an empty file
}
# Reads a script the way sed does. out gets the same script without the commands that touch files: w and W are left out, and r FILE
# becomes the text of that file. q gets an exit code of its own, so that we see when it ends sed. Fails when it is not sure.
_owl_sed_read() {
  local s=$1 c n t name=$'^.[[:blank:]]*([^\n]+)' words=$'^([^\\\\\n]|\\\\.)*'; out=
  while :; do
    [[ $s =~ ^([[:space:]\;]|\#[^$nl]*)+ ]] && _owl_sed_take; [[ $s ]] || return 0
    for n in 1 2; do                                                     # the lines it is for: 2, $, /x/, \,x, and 1~2, +3 or ~4
      if [[ $s =~ ^[[:blank:]]*([0-9]+([[:blank:]]*~[[:blank:]]*[0-9]*)?|\$|[+~][0-9]+) ]]; then _owl_sed_take
      elif [[ $s =~ ^[[:blank:]]*(/|\\.) ]]; then c=${BASH_REMATCH[0]: -1}; _owl_sed_take; _owl_sed_until "$c" 1 || return
      else break; fi
      [[ $s =~ ^[[:blank:]IM]+ ]] && _owl_sed_take; [[ $s =~ ^, ]] || break; _owl_sed_take
    done
    [[ $s =~ ^[[:space:]!]+ ]] && _owl_sed_take
    case $s in
      '') return 1 ;;
      [{}=dDgGhHnNpPxzF]*) [[ $s =~ ^. ]]; _owl_sed_take ;;
      [:btTvlL]*) [[ $s =~ ^.[[:blank:]]*[^[:space:]\;]* ]]; _owl_sed_take ;;
      [qQ]*)
        [[ $s =~ ^.[[:blank:]]*([0-9]*) ]]; s=${s:${#BASH_REMATCH}} c=${BASH_REMATCH:0:1} n=${BASH_REMATCH[1]} quits=1
        case $n in *[!0]*) (( 10#$n % 256 == 77 )) && odd=q$n; out+=$c$n ;; *) out+=${c}77 ;; esac ;;
      [aic]*) [[ $s =~ $words ]]; t=${BASH_REMATCH[0]}; _owl_sed_take; [[ $s != \\* && ! $t =~ ^.[[:blank:]]*(\\[[:space:]]*)?$ ]] || return ;;   # or the text is in the next -e
      [rRwW]*)
        [[ $s =~ $name ]] || return; c=${s:0:1} s=${s:${#BASH_REMATCH}} t=${BASH_REMATCH[1]}
        case $c in
          w | W) wrote+=("$t"); out+='{}' ;;
          R) [[ -d $t ]] && folder=1; [[ $in_place ]] && odd=R; out+='{}' ;;
          r) _owl_sed_text "$t" || return ;;
        esac ;;
      e*) runs=1; return 1 ;;
      [sy]*)
        c=${s:1:1}; [[ $c && $c != [\\$nl] ]] || return; n=; [[ $s == s* ]] && n=1; out+=${s:0:2} s=${s:2}
        _owl_sed_until "$c" $n && _owl_sed_until "$c" || return; [[ $n ]] || continue
        [[ $s =~ ^[[:blank:]gpiImMe0-9]* ]]; [[ $BASH_REMATCH == *e* ]] && { runs=1; return 1; }; _owl_sed_take
        [[ $s == w* ]] && { [[ $s =~ $name ]] || return; s=${s:${#BASH_REMATCH}}; wrote+=("${BASH_REMATCH[1]}"); } ;;
      *) return 1 ;;
    esac
  done
}
_owl_sed_take() { out+=${BASH_REMATCH[0]} s=${s:${#BASH_REMATCH[0]}}; }
_owl_sed_until() { # character, and 1 in a regular expression, where [/] is not the end : moves on behind it
  local set='^\[\^?\]?([^][]|\[[:.=][^]:.=]*[:.=]\]|\[)*\]'
  while [[ $s ]]; do
    if [[ ${s:0:1} == "$1" ]]; then out+=$1 s=${s:1}; return 0
    elif [[ $s == \\* ]]; then out+=${s:0:2} s=${s:2}
    elif [[ $2 && $s =~ $set ]]; then _owl_sed_take
    elif [[ $s == "$nl"* ]]; then return 1
    else out+=${s:0:1} s=${s:1}; fi
  done
  return 1
}
_owl_sed_text() { # file : r adds its text, as a does. Without -i that changes nothing
  local t; [[ -d $1 ]] && folder=1; [[ $in_place && $1 != /dev/stderr ]] || { out+='{}'; return; }
  [[ -e $1 || -L $1 ]] || { _owl_hidden "$1" && return 1; out+='{}'; return; }
  [[ -f $1 ]] && _owl_read "$1" && (( $(stat -Lc %s -- "$1") < 100000 )) || { odd="what it reads from $1"; return 1; }
  reads+=("$1"); IFS= read -r -d '' t < "$1" && { odd="what it reads from $1"; return 1; }
  [[ $t ]] || { out+='{}'; return; }; [[ $t == *"$nl" ]] || { odd="$1, which has no line break at its end"; return 1; }
  t=${t%"$nl"} t=${t//\\/\\\\}; out+="a\\$nl${t//"$nl"/\\$nl}"
}
END_OF_THIS_PART
cat > "$1/sh.bash" <<'END_OF_THIS_PART' || return
# sh: the same as bash -c, but it knows less than bash. What the two may read in another way gets no preview
# kind: 5
# options: -e, -i, -u, -v, -x
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ sh -c 'rm a.log'
#   deletes 1 file (10 B): a.log
#   $ sh -c 'cd old; rm a.log; touch new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ sh -c "rm -rf $nothing/"
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ sh -c 'rm {a,b}.log'
#   no preview: sh may read this in another way than bash
#   $ sh -c 'x=a.log; rm $x'
#   no preview: an earlier part of this line sets a variable first
#   $ sh -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ sh -c 'aws s3 rm x'
#   bashowl doesn't know aws, so it can't say what this does
#   $ sh -c 'cat a.log' > new
#   creates 1 file: new
#   $ sh -c 'cat a.log'
#   $ sh -ec 'rm a.log; rm b.log'
#   runs this code: rm a.log; rm b.log
#   $ sh old/a.log
#   runs old/a.log, and bashowl can't look inside
#   $ sh
#   opens sh, and what you type in there decides what changes

_owl_sh() { _owl_load bash && _owl_bash "$@"; }
END_OF_THIS_PART
cat > "$1/shred.bash" <<'END_OF_THIS_PART' || return
# shred: overwrites files, so that nothing can bring back what was in them
# kind: 1
# options: -f, -n 1, -s 5, -u, -v, -x, -z, --exact, --force, --iterations=1, --random-source=/dev/urandom, --remove, --remove=wipe, --size=5, --verbose, --zero
# declined: --random-source=b.log, -s 0x5
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; ln b.log same.log; mkdir old; ln -s a.log link; echo x > 'my file'; echo x > locked; chmod 400 locked
# examples:
#   $ shred a.log
#   overwrites 1 file (10 B): a.log
#   $ shred -u a.log
#   deletes 1 file (10 B): a.log
#   $ shred -u 'my file'
#   deletes 1 file (2 B): my file
#   $ shred b.log
#   overwrites 1 file (11 B): b.log
#   b.log has other names too, and what is in them is lost as well
#   $ shred -n 0 a.log
#   a.log stays as it is, because there is nothing to write
#   $ shred link
#   overwrites 1 file (10 B): a.log
#   link is a link, so the file it points to is wiped
#   $ shred -u link
#   deletes 1 file (5 B): link
#   overwrites 1 file (10 B): a.log
#   link is a link, so the file it points to is wiped
#   $ shred locked
#   you may not write to locked
#   $ shred -f locked
#   overwrites 1 file (2 B): locked
#   $ shred old
#   old is a folder, so shred refuses it
#   $ shred nofile
#   nofile does not exist
#   $ shred -u a.log a.log
#   deletes 1 file (10 B): a.log
#   a.log is gone by then
#   $ shred *.txt
#   nothing matches *.txt

_owl_shred() {
  _owl_getopt 'f/force n:/iterations: /random-source: /remove:: s:/size: u/ v/verbose x/exact z/zero' "$@" || return
  local f v p t i passes=3 zero= bytes= remove= force= source= many=() mounts=() real; local -A gone=() done=() names=() held=()
  needs=owner
  for f in "${flags[@]}"; do
    v=${f#*=}
    case $f in
      --force) force=1 ;; --zero) zero=1 ;; -u | --remove) remove=1 ;;
      --iterations=*) [[ $v =~ ^[0-9]{1,9}$ ]] || { _owl_fails "shred -n needs a number"; return; }; passes=$(( 10#$v )) ;;
      --remove=*) _owl_pick --remove "$v" unlink wipe wipesync || return; remove=1 ;;
      --size=*) [[ $v =~ ^[1-9][0-9]{0,17}([cbBkKMGTPE]|[kKMGTPE]i?B)?$|^0$ ]] || { why="the size $v is not covered yet"; return; }; bytes=$v ;;
      --random-source=*)
        [[ $source && $source != "$v" ]] && { _owl_fails "only one --random-source is allowed"; return; }; source=$v ;;
    esac
  done
  (( ${#args[@]} )) || { last=fail; return; }
  if [[ $source && $source != /dev/@(urandom|random|zero) ]]; then
    [[ -e $source ]] || { _owl_fails "$source does not exist"; return; }
    why="$source may be too short"; return
  fi
  (( passes += ${zero:-0} ))
  _owl_once "${args[@]}" || return; local full=("${keys[@]}") reals=() at=-1
  readarray -d '' -t reals < <(realpath -mz -- "${args[@]}" 2>/dev/null)
  (( ${#reals[@]} == ${#args[@]} )) || { why="these names could not be looked up"; return; }
  while IFS=$'\t' read -r -d '' i v p; do names[$p]="$i $v"; done < <(find -L "${args[@]/#-/./-}" -maxdepth 0 -printf '%n\t%s\t%p\0' 2>/dev/null)
  flat=1; _owl_under "${args[@]}"; flat=; [[ $remove ]] && _owl_load rm && _owl_mounts
  for p in "${args[@]}"; do
    (( at++ )); [[ $p == - ]] && { why="- means the output, and where that goes is not covered yet"; return; }
    [[ -e $p ]] || { [[ -L $p ]] && _owl_fails "$p is a broken link, so shred cannot open it" || _owl_missing "$p"; continue; }
    [[ -d $p ]] && { _owl_fails "$p is a folder, so shred refuses it"; continue; }
    [[ -p $p || -S $p ]] && { _owl_fails "$p is not a normal file, so shred refuses it"; continue; }
    [[ -c $p ]] && { why="$p is a device"; return; }
    t=${full[at]} real=${reals[at]}
    [[ ${gone[$t]} ]] && { _owl_fails "$p is gone by then"; continue; }
    [[ $remove && ${gone[$real]} ]] || [[ ${gone[$real]} ]] && { why="$p leads to something that is gone by then"; return; }
    if (( me )) && ! _owl_may w "$p"; then
      [[ $force ]] && _owl_owns "$p" || { _owl_fails "you may not write to $p"; continue; }
    fi
    [[ $remove ]] && _owl_mounted "$p" && { held[$t]=1; _owl_fails "$p is attached from somewhere else, so shred cannot delete it"; }
    [[ -b $p ]] && warn+=("this wipes the whole disk $p")
    f=$p; [[ $p == -* ]] && f=./$p; i=${names[$f]%% *} v=${names[$f]##* }
    if (( passes )) && [[ ${bytes:-$v} != 0 || -b $p ]]; then
      (( i > 1 )) && note+=("$p has other names too, and what is in them is lost as well")
      if [[ ! $remove || -L $p || ${held[$t]} ]] && [[ ! ${done[$real]} ]]; then f=$p; [[ -L $p ]] && { note+=("$p is a link, so the file it points to is wiped"); f=${real#"$PWD"/}; }; over+=("$f"); fi
      done[$real]=1
    elif [[ $remove && $v != 0 && ( -L $p || $i -gt 1 ) ]]; then why="$p has another name that would be emptied"; return
    elif [[ ! $remove ]]; then note+=("$p stays as it is, because there is nothing to write"); fi
    if [[ $remove && ! ${held[$t]} ]]; then
      del+=("$p"); gone[$t]=1
    fi
  done
  (( ${#gone[@]} )) || return
  many=("${over[@]:n[1]}"); over=("${over[@]:0:n[1]}")                     # what is deleted in the end is not overwritten too
  for p in "${many[@]}"; do t=$p; [[ $p == /* ]] || t=$PWD/$p; [[ ${gone[$t]} ]] || over+=("$p"); done
}
END_OF_THIS_PART
cat > "$1/su.bash" <<'END_OF_THIS_PART' || return
# su: opens a shell as root, or as another user, and with -c runs a command in it
# kind: 5
# options: -, -l, --login, -P, -T, --pty, --no-pty, -s /bin/bash, --shell=/bin/bash, --help, --version
# declined: -f, -g root, -G root, -m, -p, -w x, --fast, --group=root, --supp-group=root, --preserve-environment, --whitelist-environment=x
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ su -c 'mkdir /new-folder'
#   creates 1 folder: /new-folder
#   $ su -c 'rm a.log && rm b.log'
#   deletes 2 files (21 B): a.log  b.log
#   each part is judged on your files as they are now
#   $ su root -c 'rm old/*'
#   deletes 1 file (2 B): old/a.log
#   $ su - -c 'rm a.log'
#   no preview: su runs this in /root, and you may not look in there
#   $ su -c 'echo hi > /etc/new'
#   creates 1 file: /etc/new
#   $ su nosuchuser -c 'rm a.log'
#   there is no user nosuchuser
#   $ su
#   opens a shell as root, and what you type in there decides what changes
#   $ su root script
#   runs script as root, and bashowl can't look inside
#   $ su -c 'cat a.log'
#   $ su rm a.log
#   there is no user rm

_owl_su() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  [[ $name == runuser ]] && (( me )) && { _owl_fails "only root may use runuser"; _owl_ended; return; }
  w=c:fg:G:lmpPTs:w:hV; [[ $name == runuser ]] && w+=u:
  _owl_all "${rest[@]}" && _owl_options "$w" 'command/c: session-command/c: fast/f group/g: supp-group/G: login/l preserve-environment/p pty/P no-pty/T shell/s: whitelist-environment/w: user/u:' "${reply[@]}" || { _owl_ended; return; }
  [[ $opts == *[hV]* ]] && { ended=ok rest=(); return 0; }
  w=${opts//[!mpgGwfu]/}; [[ $w ]] && { why="$name -${w:0:1} is not covered yet"; return 1; }
  fresh=; [[ $opts == *l* ]] && goes=home; [[ ${args[0]} == - ]] && { goes=home; args=("${args[@]:1}"); }; [[ $goes ]] && fresh=1
  user=${args[0]-root}; _owl_user "$user" || { _owl_ended; return; }
  if [[ $opts == *s* ]]; then                                          # only root may choose another shell for a user who has a restricted one
    w=; (( me )) && { w=1; while read -r via; do [[ $via == "$shell" ]] && w=; done; } </etc/shells; [[ $w ]] || shell=${val[s]}
  fi
  if [[ ${shell##*/} == @(nologin|false) ]]; then _owl_fails "$login has no shell, so $name will refuse"; _owl_ended; return; fi
  if [[ $opts != *c* ]]; then
    (( ${#args[@]} > 1 )) || { _owl_ended "opens a shell as $login, and what you type in there decides what changes"; return; }
    _owl_ended "runs ${args[1]:0:50} as $login, and bashowl can't look inside"; return
  fi
  (( me )) && lean=1                                                     # Linux takes TMPDIR away from a program that gets root's rights this way
  rest=() code=${val[c]}; [[ $code ]] || { ended=ok; return 0; }; via=su
  return 0
}
END_OF_THIS_PART
cat > "$1/sudo.bash" <<'END_OF_THIS_PART' || return
# sudo: runs a command as root, or as another user. What it runs is previewed with the rights that user has
# kind: 5
# options: -A, -B, -C 5, -E, -e, -H, -i, -K, -k, -l, -N, -n, -p x, -S, -s, -u root, -V, -v, --askpass, --bell, --close-from=5, --edit, --help, --list, --login, --no-update,
#     --non-interactive, --preserve-env, --preserve-env=x, --prompt=x, --remove-timestamp, --reset-timestamp, --set-home, --shell, --stdin, --user=root, --user root, --validate, --version
# declined: -b, -D /tmp, -g root, -P, -R /tmp, -r x, -T 5, -t x, --background, --chdir=/tmp, --chroot=/tmp, --command-timeout=5, --group=root, --host=x, --preserve-groups, --role=x, --type=x
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ sudo mkdir /new-folder
#   creates 1 folder: /new-folder
#   $ sudo rm a.log
#   deletes 1 file (10 B): a.log
#   $ sudo -u root rm a.log && rm b.log
#   deletes 2 files (21 B): a.log  b.log
#   each part is judged on your files as they are now
#   $ sudo -u nosuchuser rm a.log
#   there is no user nosuchuser
#   $ sudo -i
#   opens a shell as root, and what you type in there decides what changes
#   $ sudo -i mkdir /new-folder
#   creates 1 folder: /new-folder
#   sudo runs this in /root
#   $ sudo -i rm a.log
#   no preview: sudo runs this in /root, and you may not look in there
#   $ sudo bash -c 'cd old && rm *; echo hi > new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ sudo cp a.log /root/x
#   no preview: you may not look inside /root
#   $ sudo echo hi > /etc/new
#   you may not write to /etc/new, and sudo does not cover the > part, so echo will not run
#   $ sudo export x=1; rm *.log
#   deletes 2 files (21 B): a.log  b.log
#   export is built into bash, so sudo cannot run it
#   $ sudo -b rm a.log
#   no preview: sudo -b is not covered yet
#   $ sudo ls
#   $ sudo -k

_owl_sudo() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  _owl_lead +ABbC:D:EeHhiKklNnPp:R:r:ST:t:U:u:g:sVv 'askpass/A background/b bell/B close-from/C: chdir/D: preserve-env/E:: edit/e group/g: set-home/H host/h: login/i remove-timestamp/K reset-timestamp/k
    list/l non-interactive/n no-update/N preserve-groups/P prompt/p: chroot/R: role/r: stdin/S shell/s type/t: command-timeout/T: other-user/U: user/u: validate/v' || { _owl_ended; return; }
  [[ $opts == *[KVvl]* ]] && { ended=unknown rest=(); return 0; }        # these only ask, or forget the password
  [[ $opts == *h* ]] && { (( ${#rest[@]} )) || { ended=ok; return 0; }; why="sudo -h is not covered yet"; return 1; }
  [[ $opts == *e* ]] && { _owl_ended "opens an editor, and what you do in there decides what changes"; return; }
  w=${opts//[!bDgPRrtTU]/}; [[ $w ]] && { why="sudo -${w:0:1} is not covered yet"; return 1; }
  user=${val[u]-root}; [[ $given != *' SHELL '* ]] || { why="SHELL is set just for this command"; return 1; }
  [[ $opts == *s* && ${SHELL@a} == *x* ]] && via=$SHELL; [[ $opts == *i* ]] && via=login
  if [[ $opts == *s* && ! $via ]]; then _owl_user "#$base_me" || return; via=$shell; fi
  [[ $opts == *E* ]] && fresh=2
  return 0
}

# ---- What sudo shares with doas, su, runuser, pkexec and run0 ----

_owl_user() { # name : looks the user up in /etc/passwd, into uid, home and shell, and its groups into gids. # starts a number
  local u id g h s l m from=; uid=
  while IFS=: read -r u _ id g _ h s; do [[ $u == "$1" || "#$id" == "$1" ]] && { uid=$id gids=$g home=$h shell=$s login=$u; break; }; done </etc/passwd
  if [[ ! $uid ]]; then
    while read -r l from; do [[ $l == passwd: ]] && break; from=files; done 2>/dev/null </etc/nsswitch.conf
    [[ ${from:-files} =~ ^(files|systemd|[[:space:]])*(#.*)?$ && $1 != '#'* ]] || { why="$1 is not in /etc/passwd, and bashowl does not ask anywhere else"; return 1; }
    _owl_fails "there is no user ${1:-with an empty name}"; return 1
  fi
  while IFS=: read -r _ _ l m; do [[ ,$m, == *",$login,"* && $l != "$gids" ]] && gids+=" $l"; done </etc/group
  return 0
}
_owl_lead() { # SHORT LONG : takes the options of a wrapper off the front of rest. They end at the first word that is none
  local lead=() hungry=
  while (( ${#rest[@]} )); do
    _owl_expand "${rest[0]}" || return
    if (( ${#reply[@]} != 1 )); then rest=("${reply[@]@Q}" "${rest[@]:1}"); continue; fi
    [[ $hungry || ${reply[0]} == -?* ]] || break
    lead+=("${reply[0]}") rest=("${rest[@]:1}"); [[ ! $hungry && ${reply[0]} == -- ]] && { dashed=1; break; }
    hungry=; _owl_options "$1" "$2" "${lead[@]}" || [[ $hungry ]] || return
  done
  [[ ! $hungry ]] || { _owl_fails "$outside stops with an error: ${lead[-1]} needs a word after it"; return 1; }
}
# Works out who a command runs as behind sudo and its relatives, in which folder, and with which variables. rest gets the command, or code and
# shell the text that a shell there would run. When there is nothing behind it, ended says how it ends.
_owl_wrapper() { # words...
  local name=$outside opts= w user=root via= fresh=1 uid gids args=() cmd=$outside; local -A val=(); rest=("${@:2}"); ended=
  _owl_load "$name" && "_owl_$name" || return
  [[ ! $ended ]] || return 0
  _owl_user "$user" || { _owl_ended; return; }
  (( ${#rest[@]} )) || [[ $code ]] || { [[ $name == sudo && ! $via || $name == doas && $opts != *s* ]] && { ended=fail goes=; return 0; }; [[ $via == login && ${shell##*/} == @(nologin|false) ]] && { _owl_fails "$login has no shell, so this will refuse"; _owl_ended; return; }; _owl_ended "opens a shell as $login, and what you type in there decides what changes"; return; }
  if [[ $via && $via != su ]]; then                                        # sudo -i and sudo -s give the words to a shell, and only $ keeps its meaning
    if [[ $via == login ]]; then goes=home; [[ ${shell##*/} != @(nologin|false) ]] || { _owl_fails "$login has no shell, so this will refuse"; _owl_ended; return; } else shell=$via; fi
    _owl_all "${rest[@]}" || return; rest=(); (( ${#reply[@]} <= 1500 )) || { why="more than 1500 names are too many here"; return 1; }
    for w in "${reply[@]}"; do [[ $w == *$'\n'* ]] && { why="a name with a line break is not covered here"; return 1; }; printf -v w %q "$w"; code+="${code:+ }$w"; done
    [[ $code == *'$'* ]] && { why="sudo -i and -s read a \$ once more, and that is not covered yet"; return 1; }
  fi
  [[ $goes == home ]] && goes=$home
  [[ $fresh ]] && scrub=$name; [[ $fresh == 2 ]] && home=; wrapped=
  (( uid == me )) || wrapped=$name
  if (( uid == 0 )); then [[ ! $root ]] && (( me == 0 && EUID == 0 )) || behind=$name; me=0 as= root=1 login=root
  elif (( uid == EUID )); then me=$EUID as= root=
  else me=$uid as=$gids root= behind=$name; fi
  if (( uid )); then masked='?'
  elif [[ $name == run0 ]]; then masked=022
  elif [[ $name == sudo ]]; then masked=${masked:-22}
  elif [[ $masked != @(022|'?') ]]; then masked=mine; fi
  return 0
}
_owl_ended() { rest=() code= goes=; [[ $why ]] && return 1; [[ $1 ]] && { _owl_blind "$1"; last=unknown; }; ended=${last:-unknown}; return 0; }
_owl_go() { # the command behind a wrapper starts in the folder goes, but the names on the line are still read in this one
  local w; if [[ $as && $outside == run0 ]]; then                         # which goes there by its full path, as that user
    [[ $goes == /* ]] || goes=$(builtin pwd -P)/$goes
    _owl_may x "$goes" || { [[ $why ]] || _owl_fails "$login may not open ${goes%/.}, so run0 cannot start there"; _owl_ended; return; }
  fi
  [[ -e $goes && $goes -ef . ]] && return
  _owl_all "${rest[@]}" || return; rest=("${reply[@]@Q}"); note+=("$outside runs this in $goes")
  if [[ -x $goes && -r $goes ]] && _owl_may x "$goes"; then from=$PWD; builtin cd -- "$goes" && return; fi
  from= lost="$outside runs this in $goes"; return 0
}
_owl_lost() { # words... : the command starts in a folder we can't see. Then only full paths are sure
  local w first=$cmd sure=; [[ $lost ]] || return
  [[ $first == @(kill|killall|pkill) ]] && return 1                        # these don't care about folders
  for w in "$@"; do
    [[ $w == /* ]] && sure=1; [[ $w == @(/*|-+([a-zA-Z])|--+([a-z-])) ]] && continue
    [[ $first == @(chmod|chown|chgrp) && $w != */* ]] && { first=; continue; }
    sure=; break
  done
  [[ $sure && $first != @(tar|git) ]] && return 1                          # without a name, find and the like look at the folder they are in
  why="$lost, and you may not look in there"
}
_owl_unsure_names() { # behind sudo, a file that seems new may be there already, in a folder you may not look inside
  local p d; local -A seen=()
  for p in "${make[@]:n[2]}" "${moved[@]:n[4]}" "${back[@]:n[7]}"; do
    d=.; [[ $p == */* ]] && d=${p%/*}; [[ ${seen[$d/]} ]] && continue; seen[$d/]=1; [[ -e $p || -L $p ]] || { _owl_hidden "$p" && return; }
  done
}
END_OF_THIS_PART
cat > "$1/tar.bash" <<'END_OF_THIS_PART' || return
# tar: packs and unpacks archives. Asks the real tar with -t what is in an archive, and with /dev/null as the archive what it would pack
# kind: 1
# options: -x, -f a.tar, --file=a.tar, --ungzip, --uncompress, -v, -vv, -p, -a, -i, -n, -s, -o, -B, -S, -l, -R, -m, -O, -P, -k, -w, -b 20,
#     -H ustar, -N 2001-01-01, --get, --extract, --verbose, --occurrence=1, --sparse, --sparse-version=1.0, --hole-detection=seek,
#     --check-device, --no-check-device, --level=0, --ignore-failed-read, --seek, --no-seek, --exclude=x, --exclude-backups,
#     --exclude-caches, --exclude-caches-all, --exclude-caches-under, --exclude-ignore=x, --exclude-ignore-recursive=x, --exclude-tag=x,
#     --exclude-tag-all=x, --exclude-tag-under=x, --exclude-vcs, --exclude-vcs-ignores, --exclude-from=/dev/null, -X /dev/null, --anchored,
#     --no-anchored, --ignore-case, --no-ignore-case, --wildcards, --no-wildcards, --wildcards-match-slash, --no-wildcards-match-slash,
#     --null, --no-null, --recursion, --no-recursion, --unquote, --no-unquote, --verbatim-files-from, --no-verbatim-files-from,
#     --add-file=a.log, -C old, --directory=old, --keep-directory-symlink, --keep-newer-files, --keep-old-files, --skip-old-files,
#     --overwrite, --overwrite-dir, --no-overwrite-dir, -U, --unlink-first, --recursive-unlink, --one-top-level, --one-top-level=top,
#     --remove-files, --ignore-command-error, --no-ignore-command-error, --to-stdout, --atime-preserve, --atime-preserve=replace,
#     --delay-directory-restore, --no-delay-directory-restore, --group=x, --owner=x, --owner-map=/dev/null, --group-map=/dev/null,
#     --mode=644, --mtime=2001-01-01, --touch, --no-same-owner, --no-same-permissions, --preserve-permissions, --same-permissions,
#     --numeric-owner, --sort=name, --preserve-order, --same-order, --acls, --no-acls, --selinux, --no-selinux, --xattrs, --no-xattrs,
#     --xattrs-exclude=x, --xattrs-include=x, --force-local, --rmt-command=x, --rsh-command=x, --blocking-factor=20, --read-full-records,
#     --ignore-zeros, --record-size=10240, --format=gnu, --old-archive, --portability, --posix, --pax-option=x=y, --auto-compress,
#     --no-auto-compress, --backup, --backup=numbered, --suffix=.old, --hard-dereference, --dereference, -h, --newer=2001-01-01,
#     --after-date=2001-01-01, --newer-mtime=2001-01-01, --one-file-system, --absolute-names, --strip-components=1, --transform=s/a/b/,
#     --xform=s/a/b/, --checkpoint, --checkpoint=10, --checkpoint-action=dot, --full-time, --index-file=names, --check-links,
#     --quoting-style=c, --quote-chars=x, --no-quote-chars=x, --block-number, --show-omitted-dirs, --show-transformed-names,
#     --show-stored-names, --totals, --utc, --warning=none, --interactive, --confirmation, -?, --help, --usage, --version, --show-defaults,
#     --show-snapshot-field-ranges, --restrict, --clamp-mtime, -V x, --label=x, -z, -j, -J, -Z, --gzip, --gunzip, --bzip2, --xz, --zstd,
#     --lzip, --lzma, --lzop, --compress, -I gzip, --use-compress-program=gzip, -W, --verify, -c, -t, -d, -r, -u, -A, --create, --list,
#     --diff, --compare, --append, --update, --catenate, --concatenate, --delete, --test-label, -T /dev/null, --files-from=/dev/null
# declined: --same-owner, -F ./x.sh, --info-script=./x.sh, --new-volume-script=./x.sh, -L 9, --tape-length=9, -M, --multi-volume,
#     --volno-file=x, -G, -g x, --incremental, --listed-incremental=x, -K a.log, --starting-file=a.log, -I ./x.sh, --to-command=./x.sh,
#     --checkpoint-action=exec=./x.sh
# folder: mkdir -p web/img old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo '<p>' > web/index.html; echo png > web/img/logo.png; tar cf a.tar a.log b.log; tar czf web.tgz web; echo '<h1>' > web/index.html; echo new > a.log; rm b.log; ln -s old link; echo 1 > 'my file'; echo 2 > -odd; mkdir -p shut/in; echo 1 > shut/in/f; tar cf shut.tar shut; echo 22 > shut/in/f; chmod 555 shut; echo v > v.log; cp v.log v.log.~1~; tar cf num.tar v.log.~1~ v.log; rm v.log.~1~
# examples:
#   $ tar -xf a.tar
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   $ tar xf a.tar -C old
#   creates 2 files: old/a.log  old/b.log
#   $ tar xf web.tgz --strip-components=1 -C old
#   creates 2 files and 1 folder: old/img  old/img/logo.png  old/index.html
#   $ tar xzf web.tgz web/img
#   overwrites 1 file (4 B): web/img/logo.png
#   $ tar xf a.tar nofile
#   nofile is not in a.tar
#   $ tar xf a.tar --wildcards '*.log' -C old
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   $ tar xkf a.tar
#   creates 1 file: b.log
#   a.log exists, so tar leaves it alone and reports an error
#   $ tar xf a.tar --skip-old-files
#   creates 1 file: b.log
#   a.log exists, so tar leaves it alone
#   $ tar xf num.tar --backup
#   no preview: the archive has backups with numbers in it too, and what --backup does then is not covered yet
#   $ tar xf a.tar --backup
#   overwrites 1 file (4 B): a.log
#   creates 2 files: a.log~  b.log
#   the old one stays as a.log~
#   $ tar xf web.tgz --one-top-level
#   overwrites 2 files (9 B): web/img/logo.png  web/index.html
#   $ tar xf shut.tar --recursive-unlink
#   no preview: you may not change what is in shut
#   $ tar xf a.tar -C nofolder
#   there is no folder nofolder, so tar will stop
#   $ tar xf nofile
#   nofile does not exist
#   $ tar xf *.zip
#   nothing matches *.zip
#   $ tar tf a.tar
#   $ tar xOf a.tar
#   $ tar cf old.tar web
#   creates 1 file: old.tar
#   $ tar czf a.tar web nofile
#   overwrites 1 file (10.2 KB): a.tar
#   nofile does not exist
#   $ tar cf old.tar
#   tar refuses to make an archive of nothing
#   $ tar cf web
#   tar refuses to make an archive of nothing
#   $ tar cf 'new one.tar' 'my file' ./-odd
#   creates 1 file: new one.tar
#   $ tar cf old.tar -odd
#   tar stops with an error: it does only one of -c -d at a time
#   $ tar cf old.tar --exclude='*.png' --remove-files web
#   deletes 1 file (5 B): web/index.html
#   creates 1 file: old.tar
#   web/img is not empty by then, so tar leaves it and reports an error
#   $ tar cf old.tar --remove-files web
#   deletes 2 files and 2 folders (9 B): web/img/logo.png  web/index.html  web  web/img
#   creates 1 file: old.tar
#   $ tar rf a.tar 'my file'
#   changes the end of 1 file (10.2 KB): a.tar
#   $ tar rf web.tgz a.log
#   web.tgz is compressed, and tar cannot change such an archive
#   $ tar f a.tar --delete b.log
#   changes what is in 1 file (10.2 KB): a.tar
#   takes out of it: b.log
#   $ tar Af a.tar web.tgz
#   no preview: web.tgz is not a plain archive, and tar may add rubbish or nothing
#   $ tar xvf a.tar | tail -1
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   tar stops halfway if what comes after the | stops reading
#   $ cat a.tar | tar x
#   no preview: the archive comes from somewhere else, so what is in it is only known once it runs
#   $ curl https://example.org/a.tgz | tar xz -C old
#   no preview: the archive comes from somewhere else, so what is in it is only known once it runs
#   $ tar xf a.tar --to-command=./x.sh
#   no preview: --to-command hands every file to another program, and nobody can know in advance what that does
#   $ tar cf box:a.tar web
#   no preview: tar takes box:a.tar for a file on another computer, unless you add --force-local
#   $ sudo tar xf a.tar -C /
#   creates 2 files: /a.log  /b.log

# Every long option of tar 1.34 and 1.35: its name, = when a word follows, =? when one may, and after the : the letter that means the same.
_owl_tar_long='catenate:A concatenate:A create:c delete diff:d compare:d append:r test-label list:t update:u extract:x get:x
check-device listed-incremental=:g incremental:G hole-detection= ignore-failed-read level= no-check-device no-seek seek:n occurrence=? sparse-version= sparse:S
add-file= directory=:C exclude= exclude-backups exclude-caches exclude-caches-all exclude-caches-under exclude-ignore= exclude-ignore-recursive= exclude-tag=
exclude-tag-all= exclude-tag-under= exclude-vcs exclude-vcs-ignores no-null no-recursion no-unquote no-verbatim-files-from null recursion files-from=:T unquote
verbatim-files-from exclude-from=:X anchored ignore-case no-anchored no-ignore-case no-wildcards no-wildcards-match-slash wildcards wildcards-match-slash
keep-directory-symlink keep-newer-files keep-old-files:k no-overwrite-dir one-top-level=? overwrite overwrite-dir recursive-unlink remove-files skip-old-files
unlink-first:U verify:W ignore-command-error no-ignore-command-error to-stdout:O to-command= atime-preserve=? clamp-mtime delay-directory-restore group= group-map=
mode= mtime= touch:m no-delay-directory-restore no-same-owner no-same-permissions numeric-owner owner= owner-map= preserve-permissions:p same-permissions:p same-owner
sort= preserve-order:s same-order:s acls no-acls no-selinux no-xattrs selinux xattrs xattrs-exclude= xattrs-include= force-local file=:f info-script=:F
new-volume-script=:F tape-length=:L multi-volume:M rmt-command= rsh-command= volno-file= blocking-factor=:b read-full-records:B ignore-zeros:i record-size= format=:H
old-archive portability:old-archive pax-option= posix label=:V auto-compress:a use-compress-program=:I bzip2:j xz:J lzip lzma lzop no-auto-compress zstd gzip:z
gunzip:z ungzip:z compress:Z uncompress:Z backup=? hard-dereference dereference:h starting-file=:K newer-mtime= newer=:N after-date=:N one-file-system
absolute-names:P suffix= strip-components= transform= xform=:transform checkpoint=? checkpoint-action= full-time index-file= check-links:l no-quote-chars=
quote-chars= quoting-style= block-number:R show-defaults show-omitted-dirs show-snapshot-field-ranges show-transformed-names show-stored-names:show-transformed-names
totals=? utc verbose:v warning= interactive:w confirmation:w help restrict usage version'

_owl_tar() {
  (( $# )) || { last=fail; return; }
  # job is what it does and f the archive. pass goes on to the real tar when we ask it for a list, and check holds what it should only look at
  local all=() pass=() check=() names=() job= jobs= f= files=0 dir=. named= many= picky= moves=0 late= newer= i=0 w o k v first bundle err=
  local order=() homes=() old= olds= nodirs= keep= unlink= backup= suffix= back= zip= zips= auto= prog= index= snap= incr= remove= ask= out= verify= perm= deref= touch= here= label= top= owner= loud= delay=
  for w in "$@"; do _owl_expand "$w" || return; all+=("${reply[@]}"); done
  if [[ " ${words[*]}" == *" "@(TAR_OPTIONS|TAPE|SIMPLE_BACKUP_SUFFIX|VERSION_CONTROL)=* || ${TAR_OPTIONS@a} == *x* && $TAR_OPTIONS ]]; then
    why="tar also takes options from a variable here"; return
  fi
  while (( i < ${#all[@]} )); do
    w=${all[i++]} first=
    if [[ $w == -- ]]; then
      for w in "${all[@]:i}"; do _owl_tar_name "$w"; done; break
    elif [[ $w == --* ]]; then
      _owl_tar_known "${w%%=*}" || { why="${w%%=*} is not covered yet"; return; }
      v=; [[ $w == *=* ]] && v=${w#*=}
      if [[ $w == *=* && $o != *=* ]]; then _owl_fails "tar stops with an error: ${w%%=*} takes no value"; return
      elif [[ $w != *=* && $o == *= ]]; then _owl_tar_next || return; fi
      _owl_tar_takes "${k:-${o%%=*}}"; [[ $why || $job == none ]] && break
    elif [[ $w == -?* || $i == 1 ]]; then                                   # letters. In the first word they need no dash, and then their values come after it
      [[ $w == -* ]] || first=1; bundle=${w#-}
      while [[ $bundle ]]; do
        k=${bundle:0:1} bundle=${bundle:1} v=
        case $k in
          [gCTXfFLbHVIKN]) if [[ ! $first && $bundle ]]; then v=$bundle bundle=; else _owl_tar_next || return; fi ;;
          [AcdrtuxGnSkUWOmpsMBiajJzZhPlRvwo?]) ;;
          *) why="-$k is not covered yet"; return ;;
        esac
        _owl_tar_takes "$k"; [[ $why || $job == none ]] && break 2
      done
    else _owl_tar_name "$w"; fi
  done
  [[ $why ]] && return; args=()
  if (( ${#check[@]} )) && ! w=$(_owl_tar_ask "${check[@]}" --version 2>&1 >/dev/null </dev/null); then
    _owl_tar_says "${w%%$'\n'*}"; _owl_fails "tar stops with an error: $err"; return
  fi
  if [[ $jobs == *' '*' '* ]]; then w="it does only one of$jobs at a time"
  elif [[ $zips == *' '*' '* ]]; then w="only one of$zips is possible"
  elif [[ $olds == *' '*' '* ]]; then w="only one of$olds is possible"
  elif [[ $job == none ]]; then return                                      # --help or --version
  elif [[ ! $job ]]; then w="it needs to know what to do, such as -x or -c"
  elif (( files > 1 )); then w="it takes only one archive, but -f comes $files times"
  elif [[ $snap && $newer ]]; then w="-g and $newer do not go together"
  elif _owl_tar_has --clamp-mtime && ! _owl_tar_has "--mtime=*"; then w="--clamp-mtime needs --mtime"
  elif [[ ! $named || $job != @(x|t|d|delete) ]] && _owl_tar_has "--occurrence*"; then w="--occurrence needs names, and -x, -t, -d or --delete"
  elif [[ $top ]] && _owl_tar_has -P; then w="--one-top-level and -P do not go together"
  elif [[ $top == '?' ]] && ! _owl_tar_top; then w="--one-top-level needs a name here"
  elif [[ $verify && $job == [xtd] ]]; then w="-W is only for writing an archive"
  elif [[ $zips && $job == @(A|r|u|delete) ]]; then w="it cannot change a compressed archive"
  elif [[ $job == [Aru] && ( $f == - || $files == 0 && ! $TAPE ) ]]; then w="it needs -f and the name of an archive"
  else w=; fi
  [[ $w && $index ]] && { why="tar stops with an error, but may write $index first"; return; }
  [[ $w ]] && { _owl_fails "tar stops with an error: $w"; return; }
  [[ $job != [td] ]] && _owl_tar_has "-K*" && { why="not every tar does the same with -K here"; return; }
  [[ $top && ( $job != [xt] || $named && ( $moves == 0 || $late ) ) ]] && { why="not every tar does the same with --one-top-level here"; return; }
  (( files )) || { f=-; [[ ${TAPE@a} == *x* && $TAPE ]] && f=$TAPE; }
  [[ $unlink ]] && old=unlink; [[ $out ]] && backup=
  [[ ! $here && ${f%%/*} == ?*:* ]] && { why="tar takes $f for a file on another computer, unless you add --force-local"; return; }
  [[ $top ]] && _owl_tar_has '--occurrence*' && { why="--occurrence and --one-top-level are not covered together"; return; }    # they make tar forget the rest of a folder
  [[ $top && $out ]] && { why="not every tar does the same with --one-top-level and -O"; return; }
  [[ $job == delete ]] && _owl_tar_has -i && { why="not every tar can take files out of an archive with -i"; return; }
  [[ $incr && $job != [ctd] ]] && { why="an incremental archive is only covered with -c"; return; }
  if [[ $backup ]]; then
    [[ $suffix ]] || suffix=${SIMPLE_BACKUP_SUFFIX:-'~'}; [[ $backup == '?' ]] && backup=${VERSION_CONTROL:-existing}
    case $backup in
      none | off) backup= ;; t | numbered) backup=numbered ;; nil | existing) backup=existing ;; never | simple) backup=simple ;;
      *) why="--backup=$backup is not covered yet"; return ;;
    esac
    [[ $suffix == */* ]] && { why="a suffix with a / in it is not covered yet"; return; }
  fi
  case $job in
    x) _owl_tar_unpack ;;
    c | r | u) _owl_tar_pack ;;
    A | delete) _owl_tar_change ;;
    t) _owl_tar_read ;;
    *) args=("$f"); [[ $job == d && $snap && ! -e $snap ]] && { _owl_tar_out "$snap" || return; }; last=maybe ;;                                           # only reads, and may find a difference
  esac
  [[ $loud && $sep == '|'* && ! $why && $job == @(x|c|r|u) && $last != fail ]] && note+=('tar stops halfway if what comes after the | stops reading')
  [[ $index && ! $why && $job != none ]] || return 0
  [[ $job == A ]] && order=("${names[@]}"); for w in "$f" "${order[@]}" "${make[@]:n[2]}" "${over[@]:n[1]}" "${del[@]:n[0]}"; do   # order: also what was there only for a moment
    [[ ${w#./} == "${index#./}" || $w -ef $index ]] && { why="tar would also write its list of names to $index"; return; }
  done
  _owl_tar_out "$index" || why=${why:-"tar cannot write $index, so it may stop"}
  return 0
}
_owl_tar_has() { # pattern : is such an option in pass? A file there stands behind --add-file=, so its name can't be taken for one
  local p; for p in "${pass[@]}"; do [[ $p == $1 ]] && return; done; return 1
}
_owl_tar_top() { # --one-top-level without a name : top becomes that of the archive without its ending
  top=${f%"${f##*[!/]}"}; top=${top##*/}
  case ${top##*.} in
    gz | Z | bz2 | lz | lzma | lzo | xz | zst) top=${top%.*}; [[ $top == ?*.tar ]] && top=${top%.tar} ;;
    tar | tgz | taz | taZ | tbz | tbz2 | tz2 | tlz | txz | tzst) top=${top%.*} ;;
    *) return 1 ;;
  esac
  [[ $top ]]
}
_owl_tar_known() { # --name : o becomes its entry and k its letter. A beginning is enough when only one option starts with it
  local e n=${1#--} hit=; o= k=
  for e in $_owl_tar_long; do
    [[ ${e%%[=:]*} == "$n" ]] && { hit=$e; break; }
    [[ $e == "$n"* ]] || continue
    if [[ ! $hit ]]; then hit=$e; elif [[ ${hit##*:} != "${e##*:}" && ${hit%=*} != "${e##*:}" ]]; then hit=-; fi
  done
  [[ $hit && $hit != - ]] || return
  o=${hit%%:*}; [[ $hit == *:* ]] && k=${hit#*:}; return 0
}
_owl_tar_next() { # v becomes the word after an option
  (( i < ${#all[@]} )) || { _owl_fails "tar needs one more word after $w"; return 1; }
  v=${all[i++]}
}
_owl_tar_name() { # a file to pack or unpack. --add-file means the same, and also works for a name that starts with a dash
  pass+=("--add-file=$1") names+=("$1"); [[ $named && $named != "$dir" ]] && many=1; [[ $named == "$dir" ]] || homes+=("$dir"); named=$dir
}
_owl_tar_file() { # a file tar reads names or patterns from
  if [[ $1 == - || -e $1 && ! -f $1 && ! $1 -ef /dev/null ]]; then why="tar reads names from ${1/#-/its input} here, and those are only known once it runs"; fi
}
_owl_tar_takes() { # option : notes what it means. v is its value
  case $1 in
    A | c | d | r | t | u | x | delete | test-label) k=-$1; [[ $1 == ??* ]] && k=--$1; [[ "$jobs " == *" $k "* ]] || jobs+=" $k"; job=$1 ;;
    \? | help | usage | version | show-defaults | show-snapshot-field-ranges) job=none ;;
    f) f=$v; (( files++ )) ;;
    C) [[ $v ]] || { why="-C without a name is not covered yet"; return; }
      if [[ $v == /* || $dir == . ]]; then dir=$v; else dir=${dir%/}/$v; fi; (( moves++ )); [[ $named ]] && late=1; pass+=("--directory=$v") ;;    # each -C starts from the one before it
    add-file) _owl_tar_name "$v" ;;
    T) _owl_tar_file "$v"; [[ $named && $named != "$dir" ]] && many=1; [[ $named == "$dir" ]] || homes+=("$dir"); named=$dir picky=-T pass+=("--files-from=$v")
      [[ -r $v ]] && LC_ALL=C command grep -aqE '^[[:space:]]*(-|\\)' -- "$v" && why="options inside $v are not covered yet" ;;
    X) _owl_tar_file "$v"; picky=-X pass+=("--exclude-from=$v") ;;
    k) _owl_tar_old -k keep ;; U) _owl_tar_old -U unlink ;; overwrite-dir) _owl_tar_old "--$1" ;; no-overwrite-dir) _owl_tar_old "--$1"; nodirs=1 ;;
    overwrite) _owl_tar_old "--$1" overwrite ;; skip-old-files) _owl_tar_old "--$1" skip ;; keep-newer-files) _owl_tar_old "--$1" keep-newer ;;
    recursive-unlink) unlink=1 ;; keep-directory-symlink) keep=1 ;;
    z) _owl_tar_zip gzip -z ;; j) _owl_tar_zip bzip2 -j ;; J) _owl_tar_zip xz -J ;; Z) _owl_tar_zip compress -Z ;;
    lzip | lzma | lzop | zstd) _owl_tar_zip "$1" "--$1" ;;
    I) _owl_tar_zip "$v" -I                                                 # only what we know, with options that can't name a file: to read an archive, we start it too
      [[ $v =~ ^(gzip|pigz|bzip2|pbzip2|lbzip2|xz|pixz|zstd|zstdmt|lzip|plzip|lzma|lzop|lz4|compress)(\ +(-[0-9dkqveT]+|--(long|fast|threads|adapt|ultra|best|extreme|rsyncable|decompress)(=[0-9]+)?))*$ ]] ||
        why="-I runs ${v:-another program}, and nobody can know in advance what that does" ;;
    a) auto=1 ;; no-auto-compress) auto= ;;
    backup) backup=${v:-${backup:-?}} ;; suffix) suffix=$v backup=${backup:-?} ;;
    g) snap=$v incr=1 ;; G) incr=1 ;;
    F | L | M | volno-file) why="an archive in several parts is not covered yet" ;;
    to-command) out="--to-command hands every file to another program, and nobody can know in advance what that does" ;;
    checkpoint-action) if [[ $v == exec* ]]; then why="--checkpoint-action runs another program"; else check+=("--$1=$v"); fi ;;
    index-file) index=$v ;; remove-files) remove=1 ;; w) ask=1 ;; O) out=1 ;; W) verify=1 ;; m) touch=1 ;;
    p) perm=1 ;; no-same-permissions) perm=0 ;; force-local) here=1 ;; h) deref=1 pass+=(-h) ;;
    owner-map | group-map) _owl_tar_file "$v"; check+=("--$1=$v") ;;
    atime-preserve | checkpoint | totals | quoting-style | warning | level) check+=("--$1${v:+=$v}") ;;
    K | N | H | V | b) [[ $v ]] || { why="an empty word after -$1 is not covered yet"; return; }
      pass+=("-$1$v"); [[ $1 == K ]] || check+=("-$1$v"); [[ $1 == N ]] && newer=-N; [[ $1 == [KN] ]] && picky=-$1; [[ $1 == V ]] && label=1 ;;
    exclude* | strip-components | transform | newer-mtime | occurrence) picky=--$1 pass+=("--$1${v:+=$v}"); [[ $1 == newer-mtime ]] && newer=--$1; [[ $1 == exclude* ]] || check+=("--$1${v:+=$v}") ;;
    one-top-level) picky=--$1 top=${v:-?}; [[ $v == [./]* || $v == *//* || /$v/ == */@(.|..)/* ]] && why="--$1=$v is not covered yet" ;;
    sort | hole-detection | sparse-version | mode | owner | group | mtime | pax-option | record-size | xattrs-*) pass+=("--$1=$v") check+=("--$1=$v") ;;
    v) loud=1 ;; delay-directory-restore) delay=1 ;; no-delay-directory-restore) delay= ;;
    same-owner) why="--same-owner is not covered yet" ;; no-same-owner) owner=0 ;;
    s | S | i | n | B | o | P) [[ $1 == o ]] && owner=0; pass+=("-$1") ;;
    null | no-null | unquote | no-unquote | *verbatim-files-from | *recursion | *anchored | *ignore-case | *wildcards* | one-file-system | clamp-mtime | old-archive | \
      posix | acls | selinux | xattrs | no-acls | no-selinux | no-xattrs | numeric-owner | no-seek | ignore-failed-read | hard-dereference) pass+=("--$1") ;;
  esac                                                                      # the others change only what it prints, or dates and owners
}
_owl_tar_old() { old=$2; [[ "$olds " == *" $1 "* ]] || olds+=" $1"; }       # what happens to a file that is in the way
_owl_tar_zip() { [[ $zips && $prog == "$1" ]] || zips+=" $2"; prog=$1 zip=$2; [[ $2 == -I ]] && zip+=$1; return 0; }
_owl_tar_ask() { # options... : the real tar. Its messages are in English, its letters are yours, and no variable gives it more options
  TAR_OPTIONS='' LC_CTYPE=${LC_ALL:-${LC_CTYPE:-$LANG}} LC_ALL='' LC_MESSAGES=C LANGUAGE='' TZ=UTC0 command tar "$@"
}
_owl_tar_says() { err=${1#*tar: }; err=${err//[\"\']/}; err=${err%"${err##*[! ]}"}; }    # a message from tar, without its name and without quotes
_owl_tar_lines() { # options... : a list from tar into nm, ty, lk, mt, md and ow. ended says how that went: ok, fail, usage, or part when there are too many
  local m own s d t rest n l; nm=() ty=() lk=() mt=() md=() ow=() says=() ended=part sum=1024 bad= fatal= up= denied= hidden=
  while read -r m own s d t rest; do
    case $m in
      =*) [[ $ended == usage ]] || { ended=fail; [[ $m == =0 ]] && ended=ok; }; break ;;
      [-dlhcbpCsDVM][-r][-w]*)
        [[ $m == V* ]] && continue
        (( ${#nm[@]} >= BASHOWL_LIMIT )) && break
        n=${rest#\"}; n=${n%\"}
        case $m in
          d*) if [[ $n == '"/' ]]; then n=; elif [[ $n == *\"/ ]]; then n=${n%\"/}/; fi ;;
          [lh]*) if [[ $m == l* ]]; then l=${n#*\" -> \"} n=${n%%\" -> \"*}; else l=${n#*\" link to \"} n=${n%%\" link to \"*}; fi
            [[ $l == *\\* ]] && printf -v l -- "${l//%/%%}"; lk[${#nm[@]}]=$l ;;
        esac
        [[ $n == *\\* ]] && printf -v n -- "${n//%/%%}"
        [[ $old == keep-newer ]] && { [[ $t == *.* ]] || t+=.; t+=000000000; mt[${#nm[@]}]="$d ${t:0:18}"; }
        [[ $remove && $s != *,* ]] && (( sum += (s + 511) / 512 * 512 + 512 + 512 * (${#n} > 90 ? 4 + ${#n} / 256 : 0) + head ))
        nm+=("$n") ty+=("${m:0:1}") md+=("${m:1:9}") ow+=("$own") ;;
      *) m="$m $own $s $d $t $rest"
        case $m in
          ' '*) ;;
          "Try "*--help*) ended=usage ;;
          *"Error is not recoverable"*) fatal=1 ;;
          *"Removing leading "*) [[ $m == *..* ]] && up=1 ;;
          *"Exiting with failure"* | *"Record size ="* | *"lone zero block"* | *"Use --wildcards"* | *"time stamp"* | *"unknown extended header"* | *"Substituting "* | *"Treating date"* | \
            *"socket ignored"* | *"These options are positional"* | *"Terminating zero"*) ;;
          *"Pattern matching"*) says+=("without --wildcards, tar takes * and ? as they are") ;;
          *"has no effect"*) _owl_tar_says "$m"; says+=("$err after the last name, and tar reports an error") ;;
          *": Not found in archive"*) _owl_tar_says "${m%: Not found*}"; says+=("$err is not in ${f/#-/the archive}") ;;
          *": Cannot stat: No such file"* | *": Cannot open: No such file"*) _owl_tar_says "${m%: Cannot *}"
            if [[ $err == *[*?[]* ]]; then says+=("nothing matches $err"); else says+=("$err does not exist"); fi ;;
          *": Cannot "*": Permission denied"*) denied=1; _owl_tar_says "${m%: Cannot *}"
            if (( me == EUID )); then says+=("you may not read $err")
            elif (( me )); then hidden=1                                    # somebody else than root may not see it either
            elif [[ $m == *": Cannot stat: "* ]]; then                      # is it there at all? Only root will see, unless tar found it in a folder by itself
              for l in "${names[@]}"; do l=${l//[\"\']/}; [[ ${l%"${l##*[!/]}"} == "${err%"${err##*[!/]}"}" ]] && hidden=1; done
              l=.; [[ $err == */* ]] && l=${err%/*}/; [[ -r $l ]] || hidden=1
            fi ;;
          *": Permission denied"*) (( me != EUID )) && { _owl_tar_says "${m%: Permission denied*}"; why="you may not read $err"; }; _owl_tar_says "$m"; bad=1 says+=("tar reports: $err") ;;
          *) _owl_tar_says "$m"; bad=1 says+=("tar reports: $err") ;;
        esac ;;
    esac
  done < <(_owl_tar_ask "$@" 2>&1 <"${from:-/dev/null}"; printf '\n=%s\n' $?)
  err=
}
_owl_tar_out() { # file : tar writes all of it anew. Fails when it can't
  local p=$1 d=.
  if [[ -d $p ]]; then _owl_fails "$p is a folder, so tar cannot write to it"; return 1; fi
  [[ -L $p ]] && { p=$(realpath -m -- "$p"); p=${p#"$PWD"/}; }
  [[ $p == */* ]] && d=${p%/*} && d=${d:-/}
  if [[ -b $p ]]; then w=($(lsblk -dno SIZE,MODEL -- "$p" 2>/dev/null)); warn+=("writes over the disk $p (${w[*]:-size unknown})")
  elif [[ -c $p || -p $p ]]; then :
  elif [[ -e $p ]]; then _owl_may w "$p" || { _owl_fails "you may not change $p, so tar will stop"; return 1; }; over+=("$p")
  elif [[ ! -d $d ]]; then (( me != EUID )) && _owl_hidden "$d" && return 1; _owl_fails "there is no folder $d, so tar will stop"; return 1
  elif ! _owl_may wx "$d"; then _owl_fails "you may not put a file in $d, so tar will stop"; return 1
  else make+=("$p"); fi
}

_owl_tar_read() { # -t only reads. Whether it ends with an error matters only when more comes after it
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= q u=()
  args=("$f") last=unknown; [[ $sep == @('&&'|'||') ]] || return
  if [[ $f == - || -e $f && ! -f $f && ! -d $f ]]; then last=maybe; return; fi
  for q in "${pass[@]}"; do [[ $q == --directory=* ]] && last=maybe || u+=("$q"); done; [[ $last == maybe ]] && return
  _owl_tar_lines -tv --quoting-style=c --file="$f" --force-local ${zip:+"$zip"} "${u[@]}"; [[ $why ]] && return
  case $ended in ok) last=ok ;; part) ;; *) last=fail; note+=("${says[@]:0:2}") ;; esac
}

# ---- Packing: asks tar what it would pack, with /dev/null as the archive, where it reads no files and writes nothing ------

_owl_tar_pack() {
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= j p q c there=1 to=$f mark left= head
  args=("$f"); [[ $f == - ]] && args=()
  if [[ $job == c ]]; then
    [[ $named ]] || { _owl_fails "tar refuses to make an archive of nothing"; job=none; return; }
    if [[ $auto && $f != - ]]; then
      case ${f##*.} in
        gz | tgz | taz) prog=gzip ;; Z | taZ) prog=compress ;; bz2 | tbz | tbz2 | tz2) prog=bzip2 ;; lz) prog=lzip ;; lzma | tlz) prog=lzma ;; xz | txz) prog=xz ;; lzo) prog=lzop ;; zst | tzst) prog=zstd ;;
      esac
    fi
    [[ $verify && $zips ]] && { _owl_fails "tar stops with an error: -W does not work with a compressed archive"; job=none; return; }
    [[ $verify && $prog ]] && { why="-W with -a is not covered yet"; return; }
    if [[ $f == - ]]; then
      for (( j = 0; j < ${#redir[@]}; j += 2 )); do [[ ${redir[j]} == '>'* ]] && to=${redir[j+1]}; done
      if [[ $to == - && $sep != '|'* && ! $hup ]]; then    # nohup puts it in a file
        _owl_fails "tar does not write an archive to the screen; it needs -f and a name"; return; fi
      [[ $to != - ]] && _owl_expand "$to" && to=${reply[0]}; why=
    fi
  else
    [[ $label ]] && { why="-V when changing an archive is not covered yet"; return; }
    [[ $remove && $job == u ]] && { why="--remove-files with -u is not covered yet"; return; }
    _owl_tar_there; there=$?; (( there > 1 )) && return
  fi
  if [[ $job != c ]]; then
    _owl_tar_order; p=; for q in "${pass[@]}"; do [[ $q == --files-from=* && -r ${q#*=} ]] && p=$(<"${q#*=}"); done 2>/dev/null
    [[ "${names[*]}$p" == *[*?[\\]* ]] && { why="not every tar takes a name with * ? [ or \\ in it here"; return; }    # Fedora's looks for it in the archive
  fi
  [[ -e $f ]] || for p in "${names[@]}"; do [[ $(realpath -ms -- "$p") == "$(realpath -ms -- "$f")" ]] && { why="$f is also among the files it packs"; return; }; done
  head=0; for p in '-S' '-H[!gouv]*' --posix '--pax-option*' --acls --selinux '--xattrs*'; do _owl_tar_has "$p" && head=2048; done    # these make longer headers
  if [[ $named || $pass ]]; then                                            # without names it still looks at its options
    [[ $named ]] || pass+=(--files-from=/dev/null); _owl_tar_lines -cvv --full-time --quoting-style=c --file=/dev/null --force-local ${incr:+-G} "${pass[@]}"; [[ $why ]] && return
    if [[ $ended == usage ]]; then _owl_fails "tar stops with an error: ${says[0]#tar reports: }"; job=none; return; fi
    [[ $verify && $ended != ok ]] && { why="-W is not covered yet when something goes wrong: ${says[0]}"; return; }
    [[ $prog && $fatal ]] && { why="tar will stop halfway, and may have made $f by then or not: ${says[0]}"; return; }    # the program that packs opens it, at its own pace
    [[ $named && $fatal && $job != c ]] && { why="tar will stop halfway: ${says[0]}"; return; }
  fi
  [[ $named ]] || { nm=() says=() fatal= ended=ok; }
  if [[ $job == c && $f != - ]]; then
    if [[ $backup && ( -f $f || -L $f && ! $deref ) ]]; then     # -h looks behind a link
      q=.; [[ $f == */* ]] && q=${f%/*}/; _owl_may wx "$q" || { why="you may not change what is in ${q%/}"; return; }
      [[ -e $f ]] || { why="$f is a link that leads nowhere, and --backup of that is not covered yet"; return; }
      _owl_tar_aside "$f" || return; over+=("$f") swap[$f]=1
    else _owl_tar_out "$f" || {
      if [[ $prog && $remove ]]; then why="tar cannot write $f, and --remove-files may delete the files all the same"
      elif [[ $prog && ( $snap || $ask ) ]]; then why="$f: ${note[-1]}"; fi; return; }
    fi
  elif [[ $job != c ]] && (( there )); then _owl_tar_out "$f" || return       # makes a new one
  elif [[ $job != c && $denied ]] && (( me != EUID && ! ${#nm[@]} )); then why="you may not read what tar would add"; return
  elif [[ $job != c ]] && (( ${#nm[@]} )); then chg+=("$f"); what='the end of'; [[ $job == u ]] && note+=("-u adds only files that are newer than their copy in it"); fi
  if [[ $snap ]]; then
    [[ $late || $moves -gt 1 ]] && { why="-g with a -C between the names is not covered yet"; return; }
    [[ -f $snap && -s $snap && "$(head -c 8 -- "$snap" | tr -d '\0')" != 'GNU tar-' ]] && { why="$snap is not a list that tar made for -g"; return; }
    _owl_tar_out "$snap" || { [[ $why ]] || why="tar cannot write $snap"; return; }
  fi
  note+=("${says[@]:0:2}")
  [[ $left ]] && note+=("$left has no effect after the last name, and tar reports an error")
  case $ended in fail) last=fail; [[ $denied && ! $says ]] && (( me != EUID )) && last=unknown && [[ $hidden ]] && last=maybe ;; part) last=unknown ;; esac; [[ $left ]] && last=fail
  if [[ $prog && $ask ]] && ! type -P -- "${prog%% *}" >/dev/null; then why="${prog%% *} is not installed, so tar will stop"; return; fi
  if [[ $prog && ! $fatal ]] && ! type -P -- "${prog%% *}" >/dev/null; then
    note+=("${prog%% *} is not installed, so tar will stop"); last=fail; [[ $remove ]] && why="--remove-files without ${prog%% *} is not covered yet"; return
  fi
  c=$named; if [[ ! $c || $c == . ]]; then c=; else c=${c%/}/; fi
  mark=.; [[ $to == */* ]] && mark=${to%/*}/
  if (( me && me != EUID )); then                                           # tar looked with your eyes, and somebody else may not get that far
    for p in "${names[@]}"; do for q in "${homes[@]:-.}"; do
      [[ $p == /* ]] && q=; q=${q:+${q%/}/}$p; while [[ $q == ?*/ ]]; do q=${q%/}; done; [[ -e $q || -L $q ]] || continue
      q=${q%/*}; q=${q:-/}; _owl_may x "$q" || { why=${why:-you may not look inside $q}; return; }
    done; done
  fi
  for (( j = 0; j < ${#nm[@]}; j++ )); do
    p=${nm[j]}; [[ $p == /* ]] || p=$c$p
    case ${ty[j]} in
      [-h]) if [[ $many && $last != fail ]]; then                  # which name belongs to which folder isn't followed
          for q in "${homes[@]}"; do [[ ${nm[j]} == /* ]] && q= || q=${q%/}/; [[ -e $q${nm[j]} ]] && ! _owl_may r "$q${nm[j]}" && last=maybe; done
        fi
        if [[ -e $p ]] && ! _owl_may r "$p"; then
          [[ $job == u ]] && { why="you may not read $p, and only tar knows if it has to"; return; }
          md[j]=; if [[ $many ]]; then last=maybe; else note+=("you may not read $p, so it will be missing"); _owl_tar_has --ignore-failed-read || last=fail; fi
        elif [[ $to != - && $p -ef $to ]]; then
          [[ $back ]] && { why="$to is also among the files it packs"; return; }; [[ $prog && $last != fail ]] && last=maybe
        fi ;;
      l) [[ $back && $(realpath -ms -- "$p") == "$(realpath -ms -- "$to")" ]] && { why="$to is also among the files it packs"; return; } ;;
      d) if (( me && me != EUID )); then for q in "${homes[@]:-.}"; do
          [[ ${nm[j]} == /* ]] && q= || q=${q%/}/; [[ -d $q${nm[j]} ]] && ! _owl_may rx "$q${nm[j]}" || continue
          [[ $why ]] && return; q+=${nm[j]}; [[ $remove || $job != c && ! $there == 1 ]] && { why="you may not look inside ${q%/}"; return; }
          [[ $last == fail ]] || last=maybe
        done; fi
        [[ $prog || $index ]] && [[ $last != fail && $to != - && $p -ef $mark ]] && last=maybe ;;     # it may see its own archive grow, and call that an error
    esac
  done
  [[ ( $index || $verify ) && $last != fail ]] && last=maybe                # -W compares afterwards, and may find a difference
  [[ $index && $says && ! -e $index ]] && { why="tar makes its list of names $index before it looks for the others"; return; }
  [[ $remove ]] && { _owl_tar_remove; [[ $why ]] && return; }
  [[ $ask && ( ${#nm[@]} -gt 0 || $says$denied && ! $fatal ) ]] && note=("${note[@]:0:n[6]}" "it will ask about each file first" "${note[@]:n[6]}")
}
_owl_tar_order() { # -r and -u read all options before the first name, and -c takes each one only for the names after it
  local p first=() rest=() tail=()
  for p in "${pass[@]}"; do
    case $p in
      --add-file=* | --files-from=*) rest+=("${tail[@]}" "$p"); tail=() left= ;;
      --directory=*) tail+=("$p"); left=-C ;;
      --exclude* | --*anchored | --*ignore-case | --*wildcards* | --recursion | --no-recursion) first+=("$p"); left=${p%%=*} ;;
      --null | --no-null | --*unquote | --*verbatim-files-from) tail+=("$p"); left=$p ;;
      -o) ;;                                                                 # means --old-archive only with -c
      *) rest+=("$p") ;;
    esac
  done
  pass=("${first[@]}" "${rest[@]}"); left=${left/#--exclude-from/-X}; [[ $job == u ]] || left=
}
_owl_tar_there() { # may it change the archive f? 0: yes, 1: there is none, so it makes one, 2: no
  local x
  if [[ -d $f ]]; then _owl_fails "$f is a folder, not an archive"; return 2; fi
  [[ -e $f ]] || return 1
  [[ -f $f ]] || { why="$f is not a plain file"; return 2; }
  _owl_may rw "$f" || { _owl_fails "you may not change $f, so tar will stop"; return 2; }
  [[ -r $f ]] || { why="you may not read $f, so I cannot look inside"; return 2; }
  [[ -s $f ]] || return 0
  x=$(od -An -tx1 -j257 -N5 -- "$f"); [[ $x == ' 75 73 74 61 72' ]] && return
  x=$(od -An -tx1 -N6 -- "$f"); x=${x// /}
  case $x in 1f8b* | 1f9d* | 425a68* | fd377a585a00 | 28b52ffd* | 4c5a4950* | 5d0000* | 894c5a4f*) _owl_fails "$f is compressed, and tar cannot change such an archive"; return 2 ;; esac
  why="$f does not look like an archive"; return 2
}
_owl_tar_aside() { # file : it gets another name before a new one takes its place. b becomes that name
  local x d=. y=0 z e; b=$1$suffix; [[ $1 == */* ]] && d=${1%/*}/
  if [[ $backup != simple ]]; then
    [[ $job == x && "/${nm[*]}" == *.~[0-9]*~* ]] && { why="the archive has backups with numbers in it too, and what --backup does then is not covered yet"; return 1; }
    [[ ! -d $d ]] || _owl_listed "$d" || return
    while IFS= read -r -d '' x; do
      [[ $x == "${1##*/}".~+([0-9])~ ]] || continue
      z=${x%\~} z=${z##*\~}; (( 10#$z > y )) && y=$(( 10#$z ))
    done < <(find "$d" -mindepth 1 -maxdepth 1 -name '*~' -printf '%f\0' 2>/dev/null)
    [[ $backup == numbered || $y -gt 0 ]] && b=$1.~$(( y + 1 ))~
  fi
  [[ -d $b ]] && { why="$b is a folder"; return 1; }
  [[ $back ]] || note+=("the old one stays as $b"); back=1
  [[ $job == x ]] && return
  if [[ -e $b || -L $b ]]; then over+=("$b") swap[$b]=1; else make+=("$b"); fi
}
_owl_tar_remove() { # --remove-files : what it packed goes away, and folders too when nothing is left in them
  local -A taken=() stay=(); local j p q x folders=() files=() left= real=()
  [[ $denied ]] && (( me != EUID )) && { why="you may not read all that tar would delete"; return; }
  [[ $many ]] && { why="--remove-files from more than one folder is not covered yet"; return; }
  [[ $incr ]] && for p in "${names[@]}"; do [[ $p == /* ]] || p=$c$p; [[ -d $p && ! -L $p ]] && { why="-g and --remove-files with a folder are not covered yet"; return; }; done    # with -V and --wildcards, tar does not even list it
  [[ $deref || $fatal || $ask || $ended == part && $prog ]] && { why="--remove-files is not covered yet here"; return; }
  [[ $ended == part ]] && more=1
  for (( j = 0; j < ${#nm[@]}; j++ )); do
    p=${nm[j]}; [[ $p == /* ]] || p=$c$p
    while [[ $p == *//* ]]; do p=${p//\/\//\/}; done; while [[ $p == ./?* ]]; do p=${p#./}; done; while [[ $p == */./* ]]; do p=${p//\/.\//\/}; done; p=${p%/} p=${p#"$PWD"/}
    [[ /$p/ == */@(.|..)/* || ! $p ]] && { why="--remove-files with . or .. in a name is not covered yet"; return; }
    real[j]=$p; if [[ -e $p && ! -L $p && $p -ef $to ]]; then [[ $prog ]] && { why="$to is also among the files it packs"; return; }; continue; fi
    [[ ${taken[$p]} && ${ty[j]} == d ]] && { why="--remove-files with the same folder twice is not covered yet"; return; }
    [[ ${taken[$p]} && $last != fail ]] && last=maybe                      # once it is big enough, tar has deleted it before it gets there again, and calls that an error
    [[ ${md[j]} && ! ${taken[$p]} ]] || continue
    taken[$p]=1 x=.; [[ $p == */* ]] && x=${p%/*} && x=${x:-/}
    _owl_may wx "$x" || { why="you may not change what is in $x"; return; }
    while [[ $x == ?*/* && ! -L $x ]]; do x=${x%/*}; done; [[ -L $x ]] && { why="--remove-files through the link $x is not covered yet"; return; }
    if [[ ${ty[j]} == d ]]; then folders+=("$p") kind[$p]=d; else files+=("$p"); fi
  done
  if (( ${#folders[@]} )); then
    [[ $incr ]] && { why="-g and --remove-files with a folder are not covered yet"; return; }    # from a list of names
    for p in "${folders[@]}"; do
      _owl_listed "$p" || return
      [[ $p -ef $mark ]] || continue
      [[ $prog ]] && { why="the new archive would be in $p, which --remove-files deletes"; return; }
      [[ -e $to ]] || stay[$p]=1 left=$p
    done
    while IFS= read -r -d '' x; do
      x=${x#./}; [[ ${taken[$x]} ]] && continue
      left=${left:-${x%/*}}; while [[ $x == ?*/* ]]; do x=${x%/*}; stay[$x]=1; done
    done < <(find "${folders[@]/#-/./-}" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
    for p in "${!stay[@]}"; do x=$p; while [[ $x == ?*/* ]]; do x=${x%/*}; stay[$x]=1; done; done
    [[ $job == c ]] && ! _owl_tar_has '-b*' && ! _owl_tar_has '--record-size*' || sum=10240    # else it may write out a part sooner
    q=; (( ${#stay[@]} )) && for p in "${real[@]}"; do                                          # tar deletes while it writes. After a folder it can't delete, it sometimes forgets others
      [[ $q && $sum -ge 10240 && $p != "$q"/* ]] && { why="$q is not empty by then, and tar may forget to delete some of what comes after it"; return; }
      [[ ${stay[$p]} ]] && q=$p
    done
    for p in "${folders[@]}"; do [[ ${stay[$p]} ]] || files+=("$p"); done
    [[ $left ]] && _owl_fails "$left is not empty by then, so tar leaves it and reports an error"
  fi
  _owl_once "${files[@]}" && del+=("${reply[@]}"); args+=("${files[@]}")
}
_owl_tar_change() { # -A and --delete
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= there p good=0 u=()
  args=("$f")
  [[ $moves != 0 || $picky || $label ]] && { why="${picky:-$([[ $label ]] && echo -V || echo -C)} with$jobs is not covered yet"; return; }
  if [[ $f == - ]]; then
    args=(); [[ $stdin ]] || { _owl_fails "tar needs -f and the name of an archive"; return; }
    last=maybe; return
  fi
  _owl_tar_there; there=$?; (( there > 1 )) && return; [[ $verify ]] && last=maybe    # -W compares with the files there are now
  if [[ $job == A ]]; then                                                  # do its options go together?
    u=(); for p in "${pass[@]}"; do [[ $p == @(-o|--add-file=*) ]] || u+=("$p"); done
    if (( ${#u[@]} )); then
      _owl_tar_lines -cvv --file=/dev/null --files-from=/dev/null "${u[@]}"; [[ $why ]] && return
      [[ $ended == usage ]] && { _owl_fails "tar stops with an error: ${says[0]#tar reports: }"; job=none; return; }
    fi
  fi
  (( there )) && { _owl_tar_out "$f" || return; }
  if [[ $job == A ]]; then
    for p in "${names[@]}"; do
      if [[ -d $p ]]; then why="$p is a folder, not an archive"; return
      elif [[ ! -e $p ]]; then _owl_missing "$p"
      elif ! _owl_may r "$p"; then _owl_fails "you may not read $p"
      elif [[ $p -ef $f ]]; then why="adding an archive to itself is not covered yet"; return
      elif [[ $(od -An -tx1 -j257 -N5 -- "$p" 2>/dev/null) != ' 75 73 74 61 72' ]]; then why="$p is not a plain archive, and tar may add rubbish or nothing"; return
      else good=1; fi
    done
    (( good && ! there )) && { chg+=("$f"); what='the end of'; }
    [[ $ask && $names ]] && note=("${note[@]:0:n[6]}" "it will ask about each archive first" "${note[@]:n[6]}")
  elif (( there )); then last=fail
  elif (( ${#names[@]} )); then
    _owl_tar_lines -tv --full-time --quoting-style=c --file="$f" --force-local "${pass[@]}"; [[ $why ]] && return
    [[ $up || $bad || $ended == usage ]] && { why="tar reports a problem with $f: ${says[0]#tar reports: }"; return; }
    note+=("${says[@]:0:2}"); [[ $ended == ok ]] || last=fail; (( ${#nm[@]} )) || return
    [[ $ended == part ]] && last=unknown
    chg+=("$f") what='what is in'; p=${nm[*]:0:4}; (( ${#nm[@]} > 4 )) && p+=" and $(( ${#nm[@]} - 4 )) more"; note+=("takes out of it: $p")
  fi
}

# ---- Unpacking: asks tar for the list, and follows in order what it would do with each name ------------------------------

_owl_tar_unpack() {
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= c real= root_=$root j q P T left= saw= mask umask_= shut=() u=() b d was= list=()
  local -A at=() new=() gone=() had=() fresh=() kids=() when=() masks=() wrote=()
  (( me )) || root_=1; needs=folder args=("$f")
  [[ $out && $out != 1 ]] && { why=$out; return; }
  [[ $many ]] && { why="unpacking into more than one folder at once is not covered yet"; return; }
  dir=${named:-$dir}
  if [[ $f == - ]]; then
    [[ $stdin ]] || { _owl_fails "tar needs -f and the name of an archive"; return; }
    _owl_expand "$stdin" || return; from=${reply[0]} args=("$from")
    [[ -f $from ]] || { [[ $out ]] || why="the archive comes from somewhere else, so what is in it is only known once it runs"; last=unknown; return; }
  elif [[ -d $f ]]; then _owl_fails "$f is a folder, not an archive"; return
  elif [[ ! -e $f ]]; then _owl_missing "$f"; return
  elif [[ ! -f $f ]]; then why="$f is not a plain file, so what is in it is only known once it runs"; return; fi
  [[ -r ${from:-$f} ]] && _owl_may r "${from:-$f}" || { if _owl_may r "${from:-$f}"; then why="you may not read ${from:-$f}, so I cannot look inside"; else _owl_fails "you may not read ${from:-$f}"; fi; return; }
  for q in "${pass[@]}"; do
    [[ $q == --directory=* ]] || u+=("$q"); done                            # where it goes doesn't change what is in the list
  list=(-tv --full-time --quoting-style=c --show-transformed-names --file="$f" --force-local ${zip:+"$zip"} "${u[@]}"); u=()
  _owl_tar_lines "${list[@]}"; [[ $why ]] && return
  if (( ! ${#nm[@]} )) && [[ $ended != ok ]]; then
    note+=("${says[@]:0:2}"); (( ${#says[@]} )) || note+=("tar stops with an error"); last=fail; return
  fi
  [[ $up ]] && { why="the archive has unusual paths in it"; return; }
  [[ $bad ]] && { why="${f/#-/the archive} may be damaged: ${says[0]#tar reports: }"; return; }
  note+=("${says[@]:0:2}"); case $ended in fail) last=fail ;; part) more=1 last=unknown ;; esac
  if [[ $out ]] || (( ! ${#nm[@]} )); then { [[ -d $dir ]] && _owl_may x "$dir" || [[ $last == fail ]]; } || last=maybe; return; fi    # only some tars then look for the folder
  [[ -d $dir ]] || { (( me != EUID )) && _owl_hidden "$dir" && return; _owl_fails "there is no folder $dir, so tar will stop"; return; }
  [[ -x $dir ]] && _owl_may x "$dir" || { why="you may not look inside $dir"; return; }
  if [[ $dir == . ]]; then c=; else c=${dir%/}/; fi
  at=([/]=$c [//]=/); [[ $root_ && $perm != 0 ]] || { _owl_umask || return; umask_=$mask; }
  if [[ $old == keep-newer ]]; then
    for q in "${nm[@]}"; do [[ -e $c$q || -L $c$q ]] && u+=("$c$q"); done
    j=0; (( ${#u[@]} )) && while read -r q; do when[${u[j++]}]=${q:0:29}; done < <(TZ=UTC0 stat -c %y -- "${u[@]}" 2>/dev/null)
  fi
  q=; [[ ! $backup && ! $top && ! $old ]] && q=1
  for (( j = 0; j < ${#nm[@]}; j++ )); do
    b=${nm[j]}; d=${b%/*} P=${at[/$d]}                                      # most are plain files in the same folder as the one before. This is _owl_tar_put for those, and takes a third of the time
    if [[ $q && $d == "$was" && ${ty[j]} == - && $P && $P != '!' && ! $shut ]]; then
      b=$P${b##*/}
      if [[ $b != */ && $b != */.. && $b != */. && ! ${new[$b]+x} && ! ${gone[$b]} && ! -L $b && ! -d $b ]]; then
        if [[ ! ${fresh[/$P]} && -e $b ]]; then gone[$b]=1 had[$b]=f; else kids[/$P]=1; fi
        order+=("$b") new[$b]=f; continue
      fi
    fi
    _owl_tar_put "${nm[j]}" "${ty[j]}"; [[ $why ]] && return
    was=; [[ ${nm[j]} == */* && ${ty[j]} != d ]] && was=$d
  done
  for q in "${order[@]}"; do                                                # what was there before, and what is there now?
    T=${new[$q]}; [[ $T ]] || continue
    if [[ ! ${had[$q]} ]]; then if [[ ! ${gone[$q]} ]]; then make+=("$q"); [[ $T == d ]] && kind[$q]=d; elif [[ $T != d || ${kind[$q]} != d ]]; then over+=("$q") swap[$q]=1; fi
    elif [[ ${had[$q]} != d || $T != d ]]; then over+=("$q") swap[$q]=1; fi
  done
  over+=("${!wrote[@]}")
  for q in "${!gone[@]}"; do [[ ${new[$q]} ]] || del+=("$q"); done
  args+=("${make[@]:n[2]}" "${over[@]:n[1]}" "${del[@]:n[0]}")
  (( ${#masks[@]} )) && _owl_tar_folders
  w="${nm[*]}"; [[ $ask && ${w// } ]] && note=("${note[@]:0:n[6]}" "it will ask about each file first" "${note[@]:n[6]}")
}
_owl_tar_fail() { [[ $err ]] || note+=("$1"); err=1 last=fail; }              # one note is enough: tar goes on with the next name
_owl_tar_in() { # folder : P becomes its real place, with a / at the end. What is missing is made, as tar does. Fails when nothing can go there
  if [[ ${at[/$1]+x} ]]; then P=${at[/$1]}; [[ $P != '!' ]]; return; fi
  local q b=${1##*/} d=; [[ $1 == */* ]] && d=${1%/*} && d=${d:-/}
  _owl_tar_in "$d" || { at[/$1]='!'; return 1; }
  b=$P$b; _owl_tar_is "$b"
  case $T in
    d) ;;
    '') _owl_tar_make "$b" d ;;
    l) [[ ${new[$b]} ]] && { why="the archive makes the link $b and then puts files behind it"; return 1; }
      [[ -e $b ]] || { why="$b is a broken link"; return 1; }
      [[ -d $b ]] || { at[/$1]='!'; return 1; }
      [[ $real ]] || real=$(realpath -- "${c:-.}")                          # one name for each file, also behind a link
      q=$(readlink -- "$b"); d=${P#"$c"}; while [[ $q == ../* || $q == .. ]]; do [[ $d ]] || break; d=${d%/}; [[ $d == */* ]] && d=${d%/*}/ || d=; q=${q:3}; done
      if [[ /$q/ == *//?* || /$q/ == */../* || $(realpath -s -- "${real%/}/$d$q") != "$(realpath -- "$b")" ]]; then
        why="not every tar goes through the link $b"; return 1               # Ubuntu's refuses links that lead out of the folder it unpacks into
      fi
      b=$(realpath -- "$b")/; b=$c${b#"${real%/}"/}; at[/$1]=$b P=$b; return ;;
    *) at[/$1]='!'; return 1 ;;
  esac
  P=$b/ at[/$1]=$b/
}
_owl_tar_is() { # path in P : T says what is there by then: d, l, f, or nothing
  T=${new[$1]}; [[ $T || ${gone[$1]} || ${fresh[/$P]} ]] && return
  if [[ -L $1 ]]; then T=l; elif [[ -d $1 ]]; then T=d; elif [[ -e $1 ]]; then T=f; fi
}
_owl_tar_make() { [[ ${new[$1]+x} ]] || order+=("$1"); new[$1]=$2 kids[/$P]=1; [[ $2 == d ]] && fresh[/$1/]=1; }    # path type
_owl_tar_gone() { # path : what is there goes away
  if [[ ${new[$1]} ]]; then new[$1]=; else gone[$1]=1 had[$1]=$T; fi
  [[ $T == [dl] ]] && at=([/]=$c [//]=/); return 0
}
_owl_tar_bare() { # folder : is it empty by then?
  [[ ${kids[/$1/]} ]] && return 1; [[ ${fresh[/$1/]} ]] && return; _owl_listed "$1" || return
  local x; while IFS= read -r -d '' x; do [[ ${gone[$1/$x]} ]] || return 1; done < <(find "${1/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null)
}
_owl_tar_empty() { # folder : --recursive-unlink deletes all that is in it
  local x; _owl_under "${1%/}/"; (( more )) && { why="there are too many files in $1 to follow"; return 1; }
  [[ $root_ ]] || for x in "${found[@]}"; do
    [[ ${kind[$x]} == d ]] && ! _owl_may rwx "$x" && { _owl_may r "$x" && _owl_empty "$x" || { x=${x%/}; why="you may not change what is in ${x#./}"; return 1; }; }
  done
  for x in "${found[@]:1}"; do [[ $1 == ./* ]] || x=${x#./}; [[ ${new[$x]} ]] || gone[$x]=1; done
}
_owl_tar_put() { # name type : one name from the list. j is its number
  local n=$1 t=$2 d= q m was src clears='not every tar does the same here: with --recursive-unlink, some first delete all that is in'
  if [[ $top ]]; then                                                       # everything goes into that folder, except what is in one of the same name
    q=$n; while [[ $q == [./]* ]]; do q=${q:1}; done
    [[ ! $q && $delay ]] && { why="not every tar does the same with --one-top-level and --delay-directory-restore"; return; }
    [[ ! $q && $last != fail && $old == @(keep-newer|unlink) ]] && last=maybe    # not every tar calls this an error
    if [[ $q/ == "$top"/* ]]; then :; elif [[ $q ]]; then n=$top/$n; else n=$top; [[ $unlink ]] && { why="$clears $c$top"; return; }; [[ $t == [dD] ]] || { why="--one-top-level leaves no name for a file in the archive"; return; }; fi
  fi
  [[ $n ]] || return 0                                                      # --strip-components left nothing of it
  if [[ /$n/ == */./* || $n == *//* ]]; then
    while [[ $n == *//* ]]; do n=${n//\/\//\/}; done; while [[ $n == */./* ]]; do n=${n/\/.\//\/}; done; while [[ $n == ./* ]]; do n=${n#./}; done; n=${n%/.}; [[ $n == . ]] && n=
  fi
  case $t in C | s) t=- ;; D) t=d ;; M) why="the archive is one of several parts"; return ;; esac
  [[ $n == ?*/ ]] && { n=${n%/}; [[ $t == - ]] && t=d; }
  [[ /$n/ == */../* || $n == / ]] && { why="the archive has unusual paths in it"; return; }
  if [[ ! $root_ ]]; then                                                   # a folder its owner may not write to closes as soon as tar has left it
    for q in "${shut[@]}"; do
      if [[ $n/ != "$q"/* ]]; then left+="|$q|"; elif [[ $left == *"|$q|"* ]]; then why="tar closes $q before $n gets there"; return; fi
    done
    [[ $t == d && ${md[j]} != ?w[xs]* ]] && { [[ $n ]] || { why="the archive closes the folder it goes into"; return; }; shut+=("$n"); }
  fi
  if [[ ! $n ]]; then                                                       # the folder it unpacks into
    if [[ $unlink ]]; then why="$clears ${c:-this folder}"
    elif [[ $old == @(keep-newer|unlink) ]]; then last=maybe                # not every tar calls this an error
      [[ $old == unlink && ! $nodirs ]] && masks[${c:-.}]=$j
    elif [[ $old != @(keep|skip|unlink) ]]; then _owl_tar_mask "${c:-.}"; fi
    return
  fi
  [[ $n == */* ]] && d=${n%/*} && d=${d:-/}
  _owl_tar_in "$d" || { [[ $why ]] || _owl_tar_fail "$c$d is not a folder, so nothing can go into it"; return; }
  q=$P${n##*/} was=$P; _owl_tar_is "$q"
  if [[ $backup && $T == [lf] ]]; then
    [[ $t == h || $back && $backup != simple && ${had[$q]} ]] && { why="--backup with a second name for a file is not covered yet"; return; }
    [[ $T == l && $deref ]] && { why="-h with the link $q in the way is not covered yet"; return; }
    _owl_tar_aside "$q" || return
    _owl_tar_gone "$q"; _owl_tar_is "$b"; [[ $T ]] && _owl_tar_gone "$b"; _owl_tar_make "$b" f; T=
  fi
  if [[ $T && $old == unlink ]]; then                                       # -U and --recursive-unlink delete first
    if [[ $T == d ]]; then
      m=${P%/}; m=${m:-${P:+/}}; m=${m:-.}; [[ $root_ || ${fresh[/$P]} ]] || _owl_may w "$m" || { why="you may not change what is in $m"; return; }
      if [[ ! $unlink ]]; then _owl_tar_bare "$q" || { _owl_tar_fail "$q is not empty, so tar cannot delete it first and reports an error"; return; }
      else [[ ${fresh[/$q/]} ]] || _owl_tar_empty "$q" || return; fi
      for m in "${!new[@]}"; do [[ $m == "$q"/* ]] && new[$m]=; done; unset -v 'kids[/$q/]'
      [[ $t == d && ! ${new[$q]} ]] && masks[$q]=$j                         # an empty one comes back with the permissions from the archive
    fi
    _owl_tar_gone "$q"; T=
  elif [[ $T == [lf] && $old == keep-newer ]]; then
    m=${when[$q]}; [[ $m ]] || { m=$(TZ=UTC0 stat -c %y -- "$q"); m=${m:0:29}; }
    [[ ${mt[j]} > $m ]] || { [[ $saw ]] || note+=("$q is as new or newer, so tar leaves it alone"); saw=1; return; }
  fi
  if [[ $t == d ]]; then
    case $T in
      '') _owl_tar_make "$q" d ;;
      d) if [[ $old == keep-newer ]]; then _owl_tar_bare "$q" || last=maybe       # tar 1.35 calls this an error
        elif [[ $old != @(keep|skip) && ! ${fresh[/$q/]} ]]; then _owl_tar_mask "$q"; [[ $why ]] && return; fi ;;
      *) [[ $old == @(keep|skip) || $T == l && $keep && -d $q ]] && return
        if [[ $T == l && -d $q && ! ${new[$q]} ]]; then
          [[ $deref ]] && { why="-h with the link $q in the way is not covered yet"; return; }
          note+=("$q is a link to a folder, and tar puts a real folder in its place")
        fi
        _owl_tar_gone "$q"; _owl_tar_make "$q" d ;;
    esac
    return
  fi
  if [[ $t == h ]]; then                                                    # a second name for a file that must be there already
    [[ $top ]] && { why="with --one-top-level, tar does not treat second names for a file the same on every system"; return; }
    src=${lk[j]}; while [[ $src == ./* ]]; do src=${src#./}; done; m=$T T=
    [[ /$src/ == */../* ]] && { why="the archive has unusual paths in it"; return; }
    d=; [[ $src == */* ]] && d=${src%/*} && d=${d:-/}
    if [[ ${at[/$d]+x} || -d $c$d ]] && _owl_tar_in "$d"; then src=$P${src##*/}; _owl_tar_is "$src"; fi
    [[ $why ]] && return; P=$was
    [[ $T ]] || { _owl_tar_fail "$n is a second name for $src, which is not there, so tar reports an error"; return; }
    [[ $T == d ]] && { why="$src is a folder"; return; }
    [[ $src == "$q" ]] && return
    [[ $m && ! ${new[$q]} && ! ${new[$src]} && $q -ef $src && ! -L $q && ! -L $src ]] && return
    [[ ${when[$src]} ]] && mt[j]=${when[$src]}; T=$m
  elif [[ $t == [cb] && ! $root_ ]]; then
    [[ $T ]] && why="a device is in the way of $q"; _owl_tar_fail "only root may make the device $q"; return
  fi
  if [[ $T ]]; then
    case $old in
      keep) _owl_tar_fail "$q exists, so tar leaves it alone and reports an error"; return ;;
      skip) [[ $saw ]] || note+=("$q exists, so tar leaves it alone"); saw=1; return ;;
    esac
    if [[ $T == d ]]; then
      if [[ $old == overwrite && $t == - ]] || ! _owl_tar_bare "$q"; then _owl_tar_fail "$q is a folder, so tar cannot put a file there"; return; fi
      for m in "${!new[@]}"; do [[ $m == "$q"/* ]] && new[$m]=; done
    elif [[ $old == overwrite && $t == - ]]; then
      [[ $T == l && $deref ]] && { why="-h with the link $q in the way is not covered yet"; return; }
      if [[ $T == f && ! ${new[$q]} && -f $q ]]; then                        # writes into the file instead of replacing it
        [[ $q -ef ${from:-$f} ]] && { why="tar would write over the archive while it reads it"; return; }
        _owl_may w "$q" || { why="you may not change $q"; return; }
        wrote[$q]=1; return
      fi
    fi
    _owl_tar_gone "$q"; unset -v 'wrote[$q]'
  fi
  if [[ $t == l ]]; then _owl_tar_make "$q" l; else _owl_tar_make "$q" f; fi
  if [[ $touch && $t != l ]]; then when[$q]=9; else when[$q]=${mt[j]}; fi
}
_owl_tar_mask() { # folder : it was there already, and tar sets its permissions anew
  [[ $nodirs ]] || { masks[$1]=$j; return; }
  [[ $perm == 1 || $root_ && $perm != 0 ]] && return
  local m=$(( 8#$(stat -L -c %a -- "$1") ))
  (( m & (07000 | umask_) )) && why="not every tar leaves the permissions of ${1%/} alone with --no-overwrite-dir"
}
_owl_tar_folders() { # it also sets the permissions of folders that were there already, and as root their owner
  local q d groups= i=0 m o got own want full= owned= k=("${!masks[@]}") hit=() b=() who=() foreign= id _; local -A us=() gs=()
  if [[ $root_ && $owner != 0 ]] && ! _owl_tar_has --numeric-owner; then   # the archive names people. Where one isn't known here, tar takes the number
    while IFS=: read -r o _ id _; do us[/$o]=$id; done </etc/passwd; while IFS=: read -r o _ id _; do gs[/$o]=$id; done </etc/group
    for q in "${k[@]}"; do
      o=${ow[masks[$q]]}; [[ ${us[/${o%%/*}]} && ${gs[/${o#*/}]} || $b ]] && continue
      while read -r m id; do
        [[ $m == @(passwd|group): && "$id " != *([[:space:]]|files|systemd|compat)?(\#*) ]] && { why="$o may be known elsewhere, and bashowl looks only in /etc"; return; }
      done 2>/dev/null </etc/nsswitch.conf                                  # asking further could need the network
      b=("${ow[@]}"); _owl_tar_lines "${list[@]}" --numeric-owner; [[ ${#ow[@]} == "${#b[@]}" ]] || { why="the archive changed just now"; return; }
    done
    for q in "${k[@]}"; do
      i=${masks[$q]} o=${b[masks[$q]]-${ow[masks[$q]]}} id=${ow[masks[$q]]}
      own=${us[/${o%%/*}]:-${id%%/*}}; who[i]=$own/${gs[/${o#*/}]:-${id#*/}}
    done; i=0
    for q in "${!who[@]}"; do ow[q]=${who[q]}; done
  fi
  [[ $perm == 1 || $root_ && $perm != 0 ]] && full=1
  while read -r got own; do
    q=${k[i++]} m=${md[masks[$q]]} want=0
    for (( o = 0; o < 9; o++ )); do [[ ${m:o:1} == [rwxst] ]] && (( want |= 256 >> o )); done
    if [[ $full ]]; then
      [[ ${m:2:1} == [sS] ]] && (( want |= 2048 )); [[ ${m:5:1} == [sS] ]] && (( want |= 1024 )); [[ ${m:8:1} == [tT] ]] && (( want |= 512 ))
    else (( want = want & ~umask_ | 8#$got & ~511 )); fi
    o=; if [[ $old == unlink && $q != "${c:-.}" && ! ( $root_ && $owner != 0 ) ]]; then     # tar made it anew, so it belongs to whoever runs tar
      d=.; [[ ${q%/} == */* ]] && d=${q%/*}/; m=0; (( me )) && { [[ $groups ]] || _owl_groups; m=${groups# }; m=${m%% *}; }; [[ -g $d ]] && m=$(stat -L -c %g -- "$d")
      [[ $own != "$me/$m" ]] && o=1 owned=1; own=
    elif [[ $root_ && $owner != 0 && $own != "${ow[masks[$q]]}" ]]; then o=1 owned=1; fi
    (( want != 8#$got )) || [[ $o ]] && { hit+=("${q%/}"); [[ $old == unlink && $q == "${c:-.}" ]] && { why="not every tar sets the permissions of ${c:-this folder} with -U"; return; }; }
    [[ $root_ || ! $own ]] || _owl_owns "$q" || foreign=$q
  done < <(stat -L -c '%a %u/%g' -- "${k[@]}" 2>/dev/null)
  if [[ $foreign ]]; then _owl_fails "${foreign%/} belongs to someone else, so tar reports an error when it sets its date"
  elif (( ${#hit[@]} )); then
    m="sets new permissions ${owned:+or owners }on ${#hit[@]} folder"; (( ${#hit[@]} > 1 )) && m+=s; note+=("$m already there: ${hit[*]:0:4}")
  fi
}
END_OF_THIS_PART
cat > "$1/tee.bash" <<'END_OF_THIS_PART' || return
# tee: writes what it reads into files
# kind: 1
# options: -a, -i, -p, --append, --ignore-interrupts
# declined: --output-error, --output-error=warn
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old
# examples:
#   $ echo hi | tee a.log
#   overwrites 1 file (10 B): a.log
#   $ echo hi | tee c.log
#   creates 1 file: c.log
#   $ echo hi | tee -a a.log
#   changes the end of 1 file (10 B): a.log
#   $ echo hi | tee a.log b.log c.log
#   overwrites 2 files (21 B): a.log  b.log
#   creates 1 file: c.log
#   $ echo hi | tee a.log ./a.log
#   overwrites 1 file (10 B): a.log
#   $ echo hi | tee old
#   old is a folder, so tee skips it
#   $ echo hi | tee nofolder/x
#   there is no folder nofolder, so tee skips it
#   $ echo hi | tee /dev/null
#   $ echo hi | tee
#   $ echo hi | tee --output-error a.log
#   no preview: --output-error is not covered yet

_owl_tee() { # something | tee [-a] file...
  _owl_words "$@" && _owl_only aip '--append|--ignore-interrupts' || return
  local f t l=() keys=()
  for f in "${args[@]}"; do
    (( me != EUID )) && [[ ! -e $f ]] && _owl_hidden "$f" && return
    [[ $f == */?(.) && ! -d $f ]] && { _owl_fails "there is no folder ${f%/*}, so tee skips it"; continue; }
    [[ -L $f ]] && { [[ -e $f ]] || { why="$f is a broken link"; return; }; f=$(realpath -- "$f"); f=${f#"$PWD"/}; }
    [[ $f != */* || -d ${f%/*}/ ]] || { _owl_fails "there is no folder ${f%/*}, so tee skips it"; continue; }
    l+=("$f")
  done
  [[ $why ]] && return; _owl_once "${l[@]}" || return
  for t in "${reply[@]}"; do
    if [[ -c $t || -p $t || -b $t ]]; then continue                     # /dev/null and friends: nothing to lose
    elif [[ -d $t ]]; then _owl_fails "$t is a folder, so tee skips it"
    elif [[ -e $t ]]; then if _owl_has a append; then chg+=("$t"); what='the end of'; else over+=("$t"); fi
    else make+=("$t"); fi
  done
}
END_OF_THIS_PART
cat > "$1/touch.bash" <<'END_OF_THIS_PART' || return
# touch: makes empty files, or sets the time of files that are there
# kind: 1
# options: -a, -c, -f, -h, -m, -d yesterday, -r b.log, -t 202001311200, --no-create, --date=yesterday, --no-dereference,
#     --reference=b.log, --time=atime
# declined: -t 01010101 -t 01010102, -t 202001311200.60
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; ln -s a.log link; ln -s old/new lost; chmod 0 closed
# examples:
#   $ touch a.log
#   changes the time of 1 file (10 B): a.log
#   $ touch new
#   creates 1 file: new
#   $ touch a.log new ./new
#   creates 1 file: new
#   changes the time of 1 file (10 B): a.log
#   $ touch .//new
#   creates 1 file: new
#   $ touch "my file" -- -odd
#   creates 2 files: my file  -odd
#   $ touch -c new a.log
#   changes the time of 1 file (10 B): a.log
#   $ touch link
#   changes the time of 1 file (10 B): a.log
#   $ touch -h link
#   changes the time of 1 file (5 B): link
#   $ touch lost
#   creates 1 file: old/new
#   $ touch old
#   changes the time of 1 folder: old
#   $ touch *.txt
#   creates 1 file: *.txt
#   nothing matches *.txt, so that becomes the name
#   $ touch nofolder/x
#   there is no folder nofolder
#   $ touch a.log/x
#   there is no folder a.log
#   $ touch new/
#   there is no folder new/
#   $ touch -d "next friday" a.log
#   changes the time of 1 file (10 B): a.log
#   $ touch -d soon a.log
#   touch cannot read the time soon
#   $ touch -t 02301200 a.log
#   there is no such time as 02301200
#   $ touch -r nofile a.log
#   nofile does not exist
#   $ touch closed/x
#   no preview: you may not look inside closed
#   $ touch -m /etc/passwd
#   /etc/passwd belongs to someone else, so touch will refuse it
#   $ touch -r a.log a.log

# _owl_target NAME REAL : the file that opening this name would lead to, into f: REAL for a link. Sets fresh when it would be a new file, and
# fails with a note when it can't be. made holds what the same command has made by then.
_owl_target() {
  local d; f=$1 fresh=
  if [[ -L $1 ]]; then f=${2#"$PWD"/}; [[ -L $f ]] && { _owl_fails "$1 is a link that leads in a circle"; return 1; }; fi
  [[ ! -e $f ]] || return 0
  [[ $1 ]] || { _owl_missing "$1"; return 1; }; _owl_hidden "$1" && return 1; _owl_hidden "$f" && return 1
  [[ $f == */ ]] && { _owl_fails "there is no folder $1"; return 1; }
  if [[ $f == */* && ! -d ${f%/*}/ ]]; then _owl_fails "there is no folder ${f%/*}"; return 1; fi
  fresh=1; [[ $1 == *[*?]* ]] && note+=("nothing matches $1, so that becomes the name"); return 0
}
_owl_blocked() { # name : with -c a missing name is fine, but not when a file stands where a folder should be
  local d=$1; while [[ ! -e $d && $d == */* ]]; do d=${d%/*}; done; [[ -e $d && ! -d $d ]] && _owl_fails "$d is not a folder"
}

_owl_touch() {
  needs=checked
  local a f fresh w i=-1 l=() opts both= at= real=() keys=(); local -A val=() made=()
  _owl_all "$@" && _owl_options acd:fhmr:t: 'no-create/c date/d: no-dereference/h reference/r: time/T:' "${reply[@]}" || return
  _owl_twice t || _owl_twice T && return
  (( ${#args[@]} )) || { last=fail; return; }
  if [[ $opts == *T* ]]; then
    w=${val[T]}; case $w in ?*) for a in access/a atime/a use/a modify/m mtime/m; do [[ $a == "$w"* ]] && { opts+=${a#*/}; w=; break; }; done ;; esac
    [[ $w || ! ${val[T]} ]] && { _owl_fails "touch does not know --time=${val[T]}"; return; }
  fi
  if [[ $opts == *t* ]]; then
    [[ $opts == *[dr]* ]] && { _owl_fails "touch takes only one of -t, -d and -r"; return; }
    w=${val[t]}; [[ $w =~ ^([0-9]{8}|[0-9]{10}|[0-9]{12})(\.[0-9]{2})?$ ]] || { _owl_fails "touch cannot read the time $w"; return; }
    a=${BASH_REMATCH[1]} w=${BASH_REMATCH[2]#.}; w=${w:-00}; (( 10#$w > 59 )) && { why="a time with $w seconds is not covered yet"; return; }
    case ${#a} in 8) printf -v a '%(%Y)T%s' -1 "$a" ;; 10) if (( 10#${a:0:2} < 69 )); then a=20$a; else a=19$a; fi ;; esac
    command date -d "${a:0:4}-${a:4:2}-${a:6:2} ${a:8:2}:${a:10:2}:$w" &>/dev/null || { _owl_fails "there is no such time as ${val[t]}"; return; }
  elif [[ $opts == *r* ]]; then
    a=${val[r]}; if [[ $opts == *h* && -L $a ]]; then :; elif [[ ! -e $a ]]; then _owl_missing "$a"; return; elif [[ $opts != *d* ]]; then at=$a; fi
  fi
  [[ $opts == *d* ]] && { command date -d "${val[d]}" &>/dev/null || { _owl_fails "touch cannot read the time ${val[d]:-in an empty word}"; return; }; }
  [[ $opts == *[dtr]* ]] || { [[ $opts == *a* && $opts != *m* || $opts == *m* && $opts != *a* ]] || both=1; }   # both times, to now
  _owl_enough; _owl_real "${args[@]}" || return
  for a in "${args[@]}"; do
    (( i++ )); [[ $a == - ]] && { [[ $as ]] && last=maybe; continue; }                                              # this means the output, mostly the terminal
    if [[ $opts == *h* ]]; then
      f=$a fresh=; [[ -e $a || -L $a ]] || { _owl_hidden "$a" && return; [[ $opts == *c* ]] || _owl_missing "$a"; continue; }
    elif [[ $opts == *c* && ! -e $a ]]; then _owl_hidden "$a" && return; _owl_blocked "$a"; continue
    elif [[ -e $a && ! -L $a ]]; then f=$a fresh=                          # the same as _owl_target says, but faster
    else _owl_target "$a" "${real[i]}" || { [[ $why ]] && return; continue; }; fi
    if [[ $fresh ]]; then [[ ${made[${real[i]}]} ]] || make+=("$f"); made[${real[i]}]=1; continue; fi
    if (( me )) || { _owl_load chmod && _owl_weak; }; then
      [[ $opts == *h* && -L $f ]] && (( ! me )) && [[ $(stat -c %u -- "$f") == 65534 ]] && { why="this container may not know who owns $f"; return; }
      if [[ $opts == *h* && -L $f ]]; then w=; (( ! me )) || [[ $(stat -c %u -- "$f") == "$me" ]] && w=1; elif _owl_owns "$f"; then w=1; else w=; [[ $both ]] && _owl_may w "$f" && w=1; fi
      [[ $w ]] || { _owl_fails "$f belongs to someone else, so touch will refuse it"; continue; }
    fi
    if [[ ! -L $f ]] && ! _owl_may w "$f" && [[ ! $why ]] && (( ! me || 8#$(stat -c %a -- "$f") & 0200 )); then why="$f cannot be changed: its disk is read-only, or the file is locked"; return; fi
    [[ $at && $at -ef $f && $opts != *h* || ${made[${real[i]}]} ]] || l+=("$f")
    [[ $opts == *h* ]] || made[${real[i]}]=1
  done
  [[ $opts == *h* ]] && { _owl_once "${l[@]}" || return; l=("${reply[@]}"); }
  chg+=("${l[@]}") what='the time of'
}
END_OF_THIS_PART
cat > "$1/truncate.bash" <<'END_OF_THIS_PART' || return
# truncate: cuts files off, or makes them longer
# kind: 1
# options: -c, -s 9, -r b.log, --no-create, --size=9, --size=+1K, --reference=b.log
# declined: -o, --io-blocks, -s 99T
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; cp b.log c.log; mkdir old closed; ln -s a.log link; ln -s nowhere lost; echo 1 > 'my file'; cp a.log tool; chmod 4755 tool; chmod 444 c.log; chmod 0 closed
# examples:
#   $ truncate -r b.log a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s 4 a.log
#   cuts 6 B off the end of 1 file: a.log
#   $ truncate -s 0 a.log
#   empties 1 file (10 B): a.log
#   $ truncate -s 4 a.log b.log new
#   creates 1 file: new
#   cuts 13 B off the end of 2 files: a.log  b.log
#   $ truncate -s 1M a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s +5 a.log ./a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s -100 "my file"
#   empties 1 file (2 B): my file
#   $ truncate -s "<10" a.log b.log
#   cuts 1 B off the end of 1 file: b.log
#   $ truncate -s %4 a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s 10 tool
#   tool will no longer run with the rights of its owner or group
#   changes permissions on 1 file (10 B): tool
#   $ truncate -s 0 link
#   empties 1 file (10 B): a.log
#   $ truncate -s 0 lost
#   creates 1 file: nowhere
#   $ truncate -c -s 0 new
#   $ truncate -s 0 old
#   old is a folder, so truncate skips it
#   $ truncate -s 5x a.log
#   5x is not a size, so truncate will refuse
#   $ truncate -s 0 nofolder/x
#   there is no folder nofolder
#   $ truncate -s 0 *.txt
#   creates 1 file: *.txt
#   nothing matches *.txt, so that becomes the name
#   $ truncate -s 0 c.log
#   no preview: you may not change c.log
#   $ truncate -s 0 closed/x
#   no preview: you may not look inside closed
#   $ truncate -s 0

_owl_size() { # a size such as 10, 4K or 2MB into size
  local n m=1 b=1024 u i; [[ $1 =~ ^[[:space:]]*([+-]?)([0-9]*)(([EGKMPQRTYZgkmt])(B|D|iB)?)?$ && ( ${BASH_REMATCH[2]} || ${BASH_REMATCH[4]} && ! ${BASH_REMATCH[1]} ) ]] || return
  n=${BASH_REMATCH[2]:-1} u=${BASH_REMATCH[4]^}; [[ ${BASH_REMATCH[5]} == [BD] ]] && b=1000
  n=${n#"${n%%[!0]*}"}; n=${n:-0}
  (( ${#n} < 16 )) || { why="a size of $1 is not covered yet"; return 1; }
  if [[ $u ]]; then
    i=KMGTPEZYRQ; i=${i%%"$u"*}; (( ${#i} < 4 )) || { why="a size of $1 is not covered yet"; return 1; }
    m=$(( b ** (${#i} + 1) ))
  fi
  (( n <= (1 << 44) / m )) || { why="a size of $1 is not covered yet"; return 1; }   # not every disk can hold files of 16 TB
  size=$(( n * m ))
}
_owl_truncate() {
  _owl_load touch || return
  local w f fresh op= size= base= old new i=-1 j=0 ino opts real=() facts=() there=() keep=() cut=0 human
  local -A val=() now=() first=() name=() drop=(); local order=() m g dropped=0 drops= groups=
  _owl_all "$@" && _owl_options cor:s: 'no-create/c io-blocks/o reference/r: size/s:' "${reply[@]}" || return
  _owl_twice s && return
  [[ $opts == *o* ]] && { why="--io-blocks is not covered yet"; return; }
  [[ $opts == *[rs]* && ${#args[@]} -gt 0 ]] || { last=fail; return; }
  if [[ $opts == *s* ]]; then
    w=${val[s]}; w=${w#"${w%%[![:space:]]*}"}
    case $w in ['<>/%']*) op=${w:0:1} w=${w:1}; w=${w#"${w%%[![:space:]]*}"}; [[ $w == [-+]* ]] && w=! ;; [-+]*) op=${w:0:1} ;; esac
    _owl_size "$w" || { [[ $why ]] || _owl_fails "${val[s]:-an empty word} is not a size, so truncate will refuse"; return; }
    [[ $op == [/%] && $size == 0 ]] && { _owl_fails "truncate cannot divide by 0"; return; }
  fi
  if [[ $opts == *r* ]]; then
    [[ $opts == *s* && ! $op ]] && { _owl_fails "with --reference, truncate needs a size that starts with + - < > / or %"; return; }
    w=${val[r]}; [[ -e $w ]] || { _owl_missing "$w"; return; }; [[ -f $w ]] || { why="$w is not a regular file"; return; }
    base=$(stat -L -c %s -- "$w"); [[ $op ]] || size=$base
  fi
  _owl_enough; _owl_real "${args[@]}" || return
  for w in "${args[@]}"; do [[ -f $w ]] && there+=("$w"); done
  (( ${#there[@]} )) && readarray -t facts < <(stat -L -c '%d:%i %s %a %g' -- "${there[@]}" 2>/dev/null)
  for w in "${args[@]}"; do
    (( i++ )); [[ $opts == *c* && ! -e $w ]] && { _owl_hidden "$w" && return; _owl_blocked "$w"; continue; }
    if [[ -e $w && ! -L $w ]]; then f=$w fresh=; else _owl_target "$w" "${real[i]}" || { [[ $why ]] && return; continue; }; fi
    if [[ $fresh ]]; then ino=${real[i]} old=0
    elif [[ -d $f ]]; then _owl_fails "$f is a folder, so truncate skips it"; continue
    elif [[ ! -f $f ]]; then _owl_fails "$f is not a regular file, so truncate skips it"; continue
    elif ! _owl_may w "$f"; then why="you may not change $f"; return
    else
      read -r ino old m g <<< "${facts[j++]}"; m=$(( 8#$m ))
      if (( m & 06000 )); then                                            # Linux takes these bits away, even when the length stays the same
        _owl_load chmod || return; w=3; (( me )) || { _owl_can 4; w=$?; }
        if (( ! w )); then :                                               # but not when root writes, outside some containers
        elif (( m & 04000 || (m & 02010) == 02010 )); then drop[$ino]=1
        elif (( w == 2 )) || { (( w == 3 )) && ! _owl_member "$g"; }; then why="$f belongs to a group you are not in"; return; fi
      fi
    fi
    if [[ ! ${first[$ino]} ]]; then order+=("$ino") name[$ino]=$f first[$ino]=$old; [[ $fresh ]] && first[$ino]=new; fi
    old=${now[$ino]:-$old}; (( ${#base} )) && old=$base
    case $op in
      '') new=$size ;; +) new=$(( old + size )) ;; -) new=$(( old > size ? old - size : 0 )) ;;
      '<') new=$(( old < size ? old : size )) ;; '>') new=$(( old > size ? old : size )) ;;
      /) new=$(( old / size * size )) ;; %) new=$(( (old + size - 1) / size * size )) ;;
    esac
    now[$ino]=$new
  done
  for ino in "${order[@]}"; do
    f=${name[$ino]} new=${now[$ino]} old=${first[$ino]}
    [[ ${drop[$ino]} ]] && { (( dropped++ )) || drops=$f; }
    if [[ $old == new ]]; then make+=("$f")
    elif (( new > old )); then chg+=("$f") what='the length of'; _owl_mark
    elif (( new < old && new )); then keep+=("$f") cut=$(( cut + old - new ))
    elif (( new < old )); then chg+=("$f") what=empties; _owl_mark
    elif [[ ${drop[$ino]} ]]; then chg+=("$f") what='permissions on'; _owl_mark; fi
  done
  (( ${#keep[@]} )) && { _owl_human $cut; chg+=("${keep[@]}") what="cuts $human off the end of"; _owl_mark; }
  (( dropped )) && _owl_dropped
}
END_OF_THIS_PART
cat > "$1/uncompress.bash" <<'END_OF_THIS_PART' || return
# uncompress: unpacks files that compress or gzip made. On most systems it is gunzip under another name
# kind: 1
# options: -c, -f, -k, -q, -v, --stdout, --force, --keep
# declined: -S x
# folder: for x in a b c; do echo $x > $x; gzip $x; done; echo new > b; mv c.gz c.Z; echo 1 > plain
# examples:
#   $ uncompress a.gz
#   deletes 1 file (24 B): a.gz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ uncompress c.Z
#   deletes 1 file (24 B): c.Z
#   creates 1 file: c
#   the new file holds what was in the old one
#   $ uncompress -f b
#   b does not end in .gz, so uncompress skips it
#   $ uncompress -f b.gz
#   deletes 1 file (24 B): b.gz
#   overwrites 1 file (4 B): b
#   the new file holds what was in the old one
#   $ uncompress nofile
#   nofile does not exist

_owl_uncompress() {
  local un_=1 p; p=$(type -P uncompress)
  [[ $p ]] && ! LC_ALL=C command grep -aq 'exec .*gzip.* -d' -- "$p" && { why="bashowl does not know this version of uncompress"; return; }
  _owl_load gzip && _owl_gzip "$@"
}
END_OF_THIS_PART
cat > "$1/unlink.bash" <<'END_OF_THIS_PART' || return
# unlink: deletes one file
# kind: 1
# options: --help, --version
# declined: none
# folder: echo 'GET / 200' > a.log; echo x > b.log; mkdir old; ln -s old link; ln -s nowhere lost; echo x > 'my file'; echo x > ./-odd
# examples:
#   $ unlink a.log
#   deletes 1 file (10 B): a.log
#   $ unlink 'my file'
#   deletes 1 file (2 B): my file
#   $ unlink link
#   deletes 1 file (3 B): link
#   $ unlink lost
#   deletes 1 file (7 B): lost
#   $ unlink -- -odd
#   deletes 1 file (2 B): -odd
#   $ unlink old
#   old is a folder, so unlink refuses it
#   $ unlink a.log b.log
#   unlink takes only one name
#   $ unlink nofile
#   nofile does not exist
#   $ unlink link/
#   link/ is a folder, so unlink refuses it
#   $ unlink $(ls)
#   no preview: $(ls) is only known once it runs

_owl_unlink() {
  _owl_getopt '' "$@" || return
  local p=${args[0]} mounts=()
  (( ${#args[@]} )) || { last=fail; return; }
  (( ${#args[@]} == 1 )) || { _owl_fails "unlink takes only one name"; return; }
  if [[ ! -e $p && ! -L $p ]]; then _owl_missing "$p"
  elif [[ -d $p && ! -L $p ]]; then _owl_fails "$p is a folder, so unlink refuses it"
  elif _owl_load rm && _owl_mounts && _owl_mounted "$p"; then _owl_fails "$p is attached from somewhere else, so unlink cannot delete it"
  else flat=1; _owl_under "$p"; flat=; del+=("$p"); fi
}
END_OF_THIS_PART
cat > "$1/unlzma.bash" <<'END_OF_THIS_PART' || return
# unlzma: unpacks files that lzma made, and puts each in the place of the old one
# kind: 1
# options: -d, -k, -f, -c, -t, -q, -v, --keep, --force, --stdout
# declined: --files, --single-stream
# folder: echo a > a; echo b > b; lzma a; lzma -k b; echo c > c; xz c
# examples:
#   $ unlzma a.lzma
#   deletes 1 file (25 B): a.lzma
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ unlzma -f b.lzma
#   deletes 1 file (25 B): b.lzma
#   overwrites 1 file (2 B): b
#   the new file holds what was in the old one
#   $ unlzma c.xz
#   c.xz is not a file unlzma can unpack

_owl_unlzma() { _owl_load xz && _owl_unlzma "$@"; }
END_OF_THIS_PART
cat > "$1/unxz.bash" <<'END_OF_THIS_PART' || return
# unxz: unpacks files that xz made, and puts each in the place of the old one
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -S .x, -F xz, -C crc32, -0, -9, -e, -T 2, -q, -v, -Q, -h, -H, -V, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --to-stdout, --no-sparse, --suffix=.x, --format=auto, --check=sha256,
#     --ignore-check, --block-size=1MiB, --block-list=1MiB, --memlimit-compress=90%, --memlimit-decompress=90%, --memlimit=90%, -M 90%,
#     --memory=90%, --no-adjust, --threads=2, --flush-timeout=100, --extreme, --fast, --best, --lzma2=preset=1, --x86, --quiet,
#     --verbose, --no-warn, --info-memory, --help, --long-help, --version
# declined: --files, --files0, --files=names, --format=raw, --single-stream
# folder: for x in a b c; do echo $x > $x; xz -T1 $x; done; echo new > b; head -c 20 a.xz > cut.xz; cp a.xz plain; cp a.xz 'my file.xz'; echo l > l; xz -T1 --format=lzma l; echo t > t.tar; xz -T1 t.tar; mv t.tar.xz t.txz; cp a.xz secret.xz; chmod 0 secret.xz
# examples:
#   $ unxz a.xz
#   deletes 1 file (60 B): a.xz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ unxz -k a.xz "my file.xz"
#   creates 2 files: a  my file
#   $ unxz b.xz
#   b exists, so unxz leaves it alone
#   $ unxz -f b.xz
#   deletes 1 file (60 B): b.xz
#   overwrites 1 file (4 B): b
#   the new file holds what was in the old one
#   $ unxz t.txz l.lzma
#   deletes 2 files (85 B): t.txz  l.lzma
#   creates 2 files: t.tar  l
#   each new file holds what was in the old one
#   $ unxz plain
#   plain does not end in .xz, so unxz skips it
#   $ unxz cut.xz
#   cut.xz is not a file unxz can unpack
#   $ unxz secret.xz
#   you may not read secret.xz
#   $ unxz a
#   a does not exist
#   $ unxz -c a.xz > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ unxz -t a.xz

_owl_unxz() { _owl_load xz && _owl_unxz "$@"; }
END_OF_THIS_PART
cat > "$1/unzip.bash" <<'END_OF_THIS_PART' || return
# unzip: unpacks zip archives. Asks the real unzip with -Z what is in the archive
# kind: 1
# options: -o, -n, -u, -q, -qq, -v, -l, -t, -p, -c, -z, -j, -a, -aa, -b, -C, -D, -DD, -K, -X, -V, -f, -T, -Z, -h, -hh, -P x, -d new, --help
# declined: -M, -B, -L, -LL, -U, -UU, -:, -^, -o-
# folder: mkdir -p web/img old shut; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo '<p>' > web/index.html; echo png > web/img/logo.png; touch -d 2020-01-01 a.log; zip -q a.zip a.log b.log; zip -qr web.zip web/img web; echo '<h1>' > web/index.html; echo new > a.log; rm b.log; cp a.zip 'my files.zip'; head -c 99 a.zip > cut.zip; echo 2 > c; zip -q -P x secret.zip c; rm c; chmod 555 shut; touch -d 2030-01-01 web/index.html; echo no > no.zip
# examples:
#   $ unzip -o a.zip
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   $ unzip a.zip
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   a.log exists, so unzip asks first
#   $ unzip -n a
#   creates 1 file: b.log
#   a.log exists, so unzip leaves it alone
#   $ unzip -u web.zip
#   web/img/logo.png is as new or newer, so unzip leaves it alone
#   $ unzip a.zip -d old
#   creates 2 files: old/a.log  old/b.log
#   $ unzip web.zip -d new
#   creates 2 files and 3 folders: new  new/web  new/web/index.html  new/web/img  new/web/img/logo.png
#   $ unzip -j web.zip -d old
#   creates 2 files: old/index.html  old/logo.png
#   $ unzip "my files.zip" b.log
#   creates 1 file: b.log
#   $ unzip -o web.zip "web/*" -x "*.png"
#   overwrites 1 file (5 B): web/index.html
#   $ unzip a.zip nofile
#   nofile is not in a.zip
#   $ unzip a.zip web.zip
#   web.zip is not in a.zip
#   unzip takes only one archive, and the other names for files in it
#   $ unzip a.zip -d shut
#   no preview: you may not change what is in shut
#   $ unzip a.zip -d no/folder
#   there is no folder no, so unzip will stop
#   $ unzip cut.zip
#   cut.zip is not an archive unzip can read
#   $ unzip secret.zip
#   no preview: some files in secret.zip need a password, and nobody knows yet if it will be right
#   $ unzip nofile.zip
#   nofile.zip does not exist
#   $ unzip -l a.zip
#   $ unzip -p a.zip a.log > new
#   creates 1 file: new
#   $ unzip -t a.zip
#   $ unzip -Z a.zip
#   $ yes | unzip a.zip
#   no preview: a.log exists, and unzip takes what it reads as the answer
#   $ unzip -Y a.zip
#   unzip stops with an error: it does not know -Y

_owl_unzip() {
  _owl_load gzip && _owl_installed || return
  local paged= pass_= tests= shows= w v i=0 all names=() skip=() given_= skipping= after= done_= dir= f= over_= fresh= newer= flat_= only= set_= opts=() plain err c= says=() nm=() ty=() dt=() locked=
  local -A at=() real_=() new=() had=(); local order=() n q P K T asked=0 left_=0 bad_=0 j line rest
  for w in UNZIP UNZIPOPT ZIPINFO ZIPINFOOPT; do _owl_environment "$w" || return; [[ ${reply[0]} ]] && { why="unzip also takes options from $w here"; return; }; done
  _owl_pack_all "$@" || return; all=("${reply[@]}"); args=()
  [[ ${all[0]} == -Z* || ${all[0]} == --help ]] && { last=maybe; return; }                  # zipinfo, which only reads
  while (( i < ${#all[@]} )); do                                            # options stand before the archive. After it come names, and only -x and -d
    w=${all[i]}; [[ $w == -?* ]] || break; (( i++ )); w=${w:1}
    while [[ $w ]]; do
      v=${w:0:1} w=${w:1}
      case $v in
        o) over_=${over_:-o} ;; n) over_=n ;; u) newer=1 ;; f) fresh=1 ;; j) flat_=1 ;; [lvz]) only=$v ;; t) only=t tests=1 ;; [cp]) only=c shows=1 ;; C) opts+=(-C) ;; T) set_=1 ;;
        [aqbDKXV]) ;; M) paged=1 ;; h) return ;;
        d) [[ $given_ ]] && { _owl_fails "unzip stops with an error: it takes -d only once"; return; }; if [[ $w ]]; then dir=$w w=; else dir=${all[i++]}; fi; given_=1 ;;
        P) [[ $pass_ ]] && { why="-P twice is not covered yet"; return; }; pass_=1; if [[ $w ]]; then w=; else (( i++ )); fi ;;
        x) why="-x before the archive is not covered yet"; return ;;
        [BLUOIW:^-]) why="-$v is not covered yet"; return ;;
        *) _owl_fails "unzip stops with an error: it does not know -$v"; return ;;
      esac
    done
  done
  [[ $i -lt ${#all[@]} ]] || { [[ $only == v ]] || last=fail; return; }
  f=${all[i++]}
  while (( i < ${#all[@]} )); do
    w=${all[i++]}
    case $w in
      -d*) if [[ ! $given_ ]]; then                                         # a second one is the name of a file in it
          if [[ $w != -d ]]; then dir=${w:2}; elif (( i < ${#all[@]} )); then dir=${all[i++]}; else _owl_fails "unzip stops with an error: it needs a folder after -d"; return; fi
          given_=1 after=${names[0]+1}${skipping:+1} done_=$skipping skipping=; continue
        fi ;;
      -x) [[ $done_ ]] && { why="a second -x is not covered yet"; return; }; [[ $skipping ]] || { skipping=1 after=; continue; } ;;
    esac
    [[ $after ]] && { why="unzip leaves out the names after -d here, and that is not covered yet"; return; }
    case $w in *) [[ $w == -* ]] && w="[-]${w:1}"; if [[ $skipping ]]; then skip+=("$w"); else names+=("$w"); fi ;;
    esac
  done
  [[ $given_ && ! $dir ]] && { why="an empty word after -d is not covered yet"; return; }
  if [[ ! -e $f ]]; then
    if [[ -e $f.zip ]]; then f+=.zip; elif [[ -e $f.ZIP ]]; then f+=.ZIP
    elif [[ $f == *[*?[]* ]] && compgen -G "$f" >/dev/null; then why="a pattern for the archive itself is not covered yet"; return
    else _owl_missing "$f"; return; fi
  fi
  args=("$f")
  [[ $fresh && $over_ == n || $tests && $shows || $newer$fresh && $tests$shows ]] && { _owl_fails "unzip stops with an error: these options do not go together"; return; }
  if [[ -d $f ]]; then _owl_fails "$f is a folder, not an archive"; return; fi
  [[ -f $f ]] || { why="$f is not a plain file, so what is in it is only known once it runs"; return; }
  _owl_read "$f"; case $? in 1) _owl_fails "you may not read $f"; return ;; 2) why="you may not read $f, so I cannot look inside"; return ;; esac
  if [[ $set_ ]]; then
    (( ${#names[@]} + ${#skip[@]} )) && { why="-T with names is not covered yet"; return; }
    timeout -s KILL .2 unzip -Z -h "${f/#-/./-}" &>/dev/null </dev/null || { _owl_fails "$f is not an archive unzip can read"; return; }
    [[ $only ]] && { _owl_unzip_whole -t || { why="$f may be damaged, and then -T does nothing"; return; }; }
    chg+=("$f") what='the time of'; note+=("-T gives the archive the time of the newest file in it$([[ $only ]] || echo ', and unpacks nothing')"); needs=owner; return; fi
  [[ $paged && ! $only ]] && { why="with -M it stops after each screen, and a q ends it there"; return; }
  if [[ $only ]]; then
    last=unknown; [[ $sep == @('&&'|'||') ]] && { _owl_unzip_whole -t; case $?${names[0]+.}${skip[0]+.} in 0) last=ok ;; 124* | 137*) ;; *) last=maybe ;; esac; }; return
  fi
  local read_=; _owl_unzip_list; [[ $why || $last == fail && ${#nm[@]} -eq 0 && ( ! $given_ || ! $read_ ) ]] && return
  if [[ $given_ ]]; then
    c=${dir%"${dir##*[!/]}"}; c=${c:-/}
    if [[ -d $c ]]; then [[ -x $c ]] && _owl_may x "$c" || { why="you may not look inside $c"; return; }
    elif [[ ! -e $c ]] && (( me != EUID )) && _owl_hidden "$c"; then return
    elif [[ $fresh ]]; then why="$c is not there, and with -f unzip then works in this folder"; return
    elif [[ -e $c || -L $c ]]; then _owl_fails "$c is not a folder, so unzip will stop"; return
    elif [[ $c == */* && ! -d ${c%/*}/ ]]; then _owl_fails "there is no folder ${c%/*}, so unzip will stop"; return
    else make+=("$c"); kind[$c]=d; fi
    [[ $c == / ]] || c+=/
  fi
  (( ${#nm[@]} )) || { needs=folder; return; }
  _owl_unzip_whole -t; case $? in
    0) ;; 124 | 137) note+=("only right if $f is not damaged: that takes too long to check") ;;
    *) why="$f may be damaged: unzip -t finds an error in it"; return ;; esac
  at=([/]=$c) real_=([/]=$(realpath -m -- "${c:-.}")); real_[/]=${real_[/]%/}
  [[ $newer$fresh ]] && { _owl_unzip_times || return; }
  for j in "${!nm[@]}"; do _owl_unzip_put "${nm[j]}" "${ty[j]}"; [[ $why ]] && return; done
  for q in "${order[@]}"; do if [[ ${had[$q]} ]]; then over+=("$q"); swap[$q]=1; else make+=("$q"); [[ ${new[$q]} == d ]] && kind[$q]=d; [[ ${new[$q]} == l ]] && kind[$q]=l; fi; done
  needs=folder args+=("${make[@]:n[2]}" "${over[@]:n[1]}")
}
_owl_unzip_whole() { timeout -s KILL .2 unzip "$@" -qq -- "${f/#-/./-}" &>/dev/null </dev/null; }
_owl_unzip_list() { # what is in it, into nm, ty and dt. The real unzip knows which names fit a pattern
  local m v h s x z code l=() e=0
  [[ ${f##*/} == *[*?[\\]* ]] && { why="an archive with * ? [ or \\ in its name is not covered yet"; return; }
  while IFS= read -r line; do
    case $line in
      '='*) code=${line#=} ;;
      "caution: excluded"*) w=${line##*not matched:  }; w=${w/#\[-\]/-}; says+=("$w is not in $f") ;;
      "caution: "*"filename not matched:  "*) w=${line##*not matched:  }; w=${w/#\[-\]/-}; says+=("$w is not in $f"); last=fail; [[ $w == *.zip && -e $w ]] && says+=("unzip takes only one archive, and the other names for files in it") ;;
      [-dl?bcps][-r][-w]* | [-dl?bcps]?[-w]*" "*.*" "*)
        read -r m v h s x z rest <<< "$line"                                # mode, version, system, size, kind of text, method, then the time and the name
        line=${line#*" $z "}; w=${line%% *} q=${line#"$w "}
        (( ${#nm[@]} >= 1000 || ${#nm[@]} >= BASHOWL_LIMIT )) && { more=1 last=unknown; break; }
        [[ $w =~ ^[0-9]{8}\.[0-9]{6}$ && $q ]] || { why="the list of $f could not be read"; return; }
        [[ $x == [A-Z]* ]] && locked=1
        [[ $q == *['^\\?']* || $q == *\;+([0-9]) || $q == /* || /$q/ == */@(.|..)/* || $q == *//* ]] && { why="$f has unusual names in it"; return; }
        case $m in l*) m=l ;; d*) m=d; [[ $q == */ ]] || { why="$f has unusual names in it"; return; } ;; [-?]*) m=f ;; *) why="$f has something else than files in it"; return ;; esac
        [[ $q == */ ]] && m=d q=${q%/}
        nm+=("$q") ty+=("$m") dt+=("$w") ;;
      *"cannot find"* | *"End-of-central-directory signature not found"* | *"zipfile corrupt"* | *"error ["*) e=1 ;;
      Empty\ zipfile*) _owl_fails "there is nothing in $f"; return ;;
      "Archive: "* | "Zip file size"* | [0-9]*" file"*) ;;
      "") ;;
      *warning* | *error*) e=1 ;;
    esac
  done < <(LC_MESSAGES=C unzip -Z -s -T -h "${opts[@]}" "$f" "${names[@]}" ${skip[0]+-x "${skip[@]}"} 2>&1 </dev/null; printf '\n=%s\n' "$?")
  (( e )) && { if (( ${#nm[@]} )); then why="$f may be damaged"; else _owl_fails "$f is not an archive unzip can read"; fi; return; }
  [[ $locked ]] && { why="some files in $f need a password, and nobody knows yet if it will be right"; return; }
  read_=1 note+=("${says[@]:0:2}"); (( ${#nm[@]} )) || { [[ $last == fail ]] || _owl_fails "there is nothing to unpack in $f"; }
}
_owl_unzip_times() { # seconds since 1970 for every file in the list, into dt
  local l=() w
  for w in "${dt[@]}"; do l+=("${w:0:4}-${w:4:2}-${w:6:2} ${w:9:2}:${w:11:2}:${w:13:2}"); done
  readarray -t dt < <(printf '%s\n' "${l[@]}" | date -f - +%s 2>/dev/null)
  (( ${#dt[@]} == ${#l[@]} )) || { why="the times in $f could not be read"; return 1; }
}
_owl_unzip_in() { # folder in the archive : P becomes its place, with a / at the end. What is missing is made. Fails when nothing can go there
  P=${at[/$1]} K=${real_[/$1]}; [[ $P != '!' ]] || return; [[ $1 && ! ${at[/$1]+x} ]] || return 0
  local b=${1##*/} up=; [[ $1 == */* ]] && up=${1%/*}
  _owl_unzip_in "$up" || { at[/$1]='!'; return 1; }
  b=$P$b
  if [[ ${new[$b]} ]]; then
    [[ ${new[$b]} == l ]] && { why="$f makes the link $b and then puts files behind it"; return 1; }
    [[ ${new[$b]} == d ]] || { at[/$1]='!'; return 1; }; K+=/${1##*/}
  elif [[ -d $b ]]; then
    if [[ -L $b ]]; then K=$(realpath -- "$b"); for up in "${real_[@]}"; do [[ $up == "$K" ]] && { why="$f puts files into $b and also where that link leads"; return 1; }; done; else K+=/${1##*/}; fi
  elif [[ -e $b || -L $b ]]; then at[/$1]='!'; return 1
  elif [[ $fresh ]]; then (( me == EUID )) || _owl_hidden "$b"; at[/$1]='!'; return 2
  else new[$b]=d; order+=("$b"); K+=/${1##*/}; fi
  P=$b/ at[/$1]=$P real_[/$1]=$K
}
_owl_unzip_put() { # name type : one name from the list. j is its number
  local n=$1 t=$2 d= q s
  if [[ $flat_ ]]; then [[ $t == d ]] && return; n=${n##*/}; elif [[ $t == d ]]; then d=$n; elif [[ $n == */* ]]; then d=${n%/*}; fi
  if ! _owl_unzip_in "$d"; then
    [[ $why || $fresh && ! -e $c$d && ! -L $c$d ]] || { (( bad_++ )) || _owl_fails "$c$d is not a folder, so nothing can go into it"; last=fail; }; return
  fi
  [[ $t == d ]] && return
  q=$P${n##*/}
  if [[ ${new[$q]} ]]; then
    [[ ${new[$q]} == d || $newer$fresh ]] && { why="$f has $n twice"; return; }
    [[ $over_ == n ]] && return
    [[ $over_ ]] || _owl_unzip_asks "$q" || return
    [[ ${new[$q]} == "$t" ]] || new[$q]=$t; return
  fi
  if [[ -d $q && ! -L $q ]]; then why="$q is a folder, and $f has a file with that name"; return; fi
  if [[ ! -e $q && ! -L $q ]]; then [[ $fresh ]] && { (( me == EUID )) || _owl_hidden "$q"; return; }; new[$q]=$t; order+=("$q"); return; fi
  if [[ $newer$fresh && ! -L $q ]]; then
    s=$(stat -c %Y -- "$q")
    (( dt[j] - s == 1 && s % 2 )) && { why="$q and the one in $f are almost equally old"; return; }
    (( s >= dt[j] )) && { (( left_++ )) || note+=("$q is as new or newer, so unzip leaves it alone"); return; }
  fi
  [[ $over_ == n ]] && { (( left_++ )) || note+=("$q exists, so unzip leaves it alone"); return; }
  [[ $over_ ]] || _owl_unzip_asks "$q" || return
  new[$q]=$t had[$q]=1; order+=("$q")
}
_owl_unzip_asks() { # name : it is there already
  [[ $stdin ]] && { why="$1 exists, and unzip takes what it reads as the answer"; return 1; }
  (( asked++ )) || note+=("$1 exists, so unzip asks first"); last=maybe
}
END_OF_THIS_PART
cat > "$1/unzstd.bash" <<'END_OF_THIS_PART' || return
# unzstd: unpacks files that zstd made. It keeps the old file, unless you add --rm
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -q, -v, -n, -C, -r, -T2, -T0, -M128, -B1000, -19, -1, -h, -H, -V, -o new, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --quiet, --verbose, --rm, --ultra, --long, --long=27, --fast, --fast=3,
#     --adapt, --check, --no-check, --sparse, --no-sparse, --no-progress, --progress, --content-size, --no-content-size, --single-thread,
#     --threads=2, --threads 2, --memory=128MB, --memlimit=128MB, --memlimit-decompress=128MB, --rsyncable, --size-hint=9,
#     --stream-size=9, --compress-literals, --no-compress-literals, --no-dictID, --zstd=strategy=3, --format=zstd,
#     --output-dir-flat old, --output-dir-flat=old, --priority=rt, --auto-threads=logical, --pass-through, --asyncio, --no-asyncio, -b1, -p,
#     --jobsize=1M, --block-size=1M, --target-compressed-block-size=2000, --row-match-finder, --no-row-match-finder, --help, --version
# declined: --train, --train-cover, --train-fastcover, --train-legacy, --patch-from=a.log, --patch-apply=a.log, --filelist=names,
#     --trace=x, --output-dir-mirror=old, --output-dir-flat=new, --exclude-compressed, --rm -c
# folder: mkdir old; for x in a b c; do echo $x > $x; zstd -q --rm $x; done; echo new > b; head -c 9 a.zst > cut.zst; cp a.zst plain; cp a.zst 'my file.zst'; echo t > t.tar; zstd -q --rm t.tar; mv t.tar.zst t.tzst; cp a.zst secret.zst; chmod 0 secret.zst; echo g > g; gzip g; ln -s a.zst link.zst
# examples:
#   $ unzstd a.zst
#   creates 1 file: a
#   $ unzstd --rm a.zst "my file.zst"
#   deletes 2 files (30 B): a.zst  my file.zst
#   creates 2 files: a  my file
#   each new file holds what was in the old one
#   $ unzstd b.zst
#   overwrites 1 file (4 B): b
#   b exists, so unzstd asks first
#   $ unzstd -f b.zst
#   overwrites 1 file (4 B): b
#   $ unzstd t.tzst
#   creates 1 file: t.tar
#   $ unzstd a.zst -o old/new
#   creates 1 file: old/new
#   $ unzstd plain
#   plain does not end in .zst, so unzstd skips it
#   $ unzstd cut.zst
#   cut.zst is not a file unzstd can unpack
#   $ unzstd -f cut.zst b.zst
#   no preview: one of these files is damaged or something else, and unzstd may stop there
#   $ unzstd link.zst
#   link.zst is a link, and unzstd skips those without -f
#   $ unzstd secret.zst
#   you may not read secret.zst
#   $ unzstd a
#   a does not exist
#   $ cat a.zst | unzstd -o new
#   no preview: what unzstd unpacks comes from somewhere else, so it is only known once it runs
#   $ unzstd -c a.zst > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ unzstd -t a.zst

_owl_unzstd() { _owl_load zstd && _owl_unzstd "$@"; }
END_OF_THIS_PART
cat > "$1/xz.bash" <<'END_OF_THIS_PART' || return
# xz: compresses files, and puts each new file in the place of the old one
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -S .x, -F xz, -C crc32, -0, -9, -e, -T 2, -q, -v, -Q, -h, -H, -V, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --to-stdout, --no-sparse, --suffix=.x, --format=auto, --check=sha256,
#     --ignore-check, --block-size=1MiB, --block-list=1MiB, --memlimit-compress=90%, --memlimit-decompress=90%, --memlimit=90%, -M 90%,
#     --memory=90%, --no-adjust, --threads=2, --flush-timeout=100, --extreme, --fast, --best, --lzma2=preset=1, --x86, --quiet,
#     --verbose, --no-warn, --info-memory, --help, --long-help, --version
# declined: --files, --files0, --files=names, --format=raw, --single-stream
# folder: mkdir -p old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo old > c.log; xz -T1 -k c.log; echo new > c.log; ln -s a.log link; echo 5 > hard; ln hard hard2; echo nothing > broken.xz; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; xz -T1 web.tar; mv web.tar.xz web.txz
# examples:
#   $ xz a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.xz
#   the new file holds what was in the old one
#   $ xz -9ek a.log "my file"
#   creates 2 files: a.log.xz  my file.xz
#   $ xz c.log
#   c.log.xz exists, so xz leaves it alone
#   $ xz -f c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (60 B): c.log.xz
#   the new file holds what was in the old one
#   $ xz -d web.txz
#   deletes 1 file (60 B): web.txz
#   creates 1 file: web.tar
#   the new file holds what was in the old one
#   $ xz --format=lzma a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.lzma
#   the new file holds what was in the old one
#   $ xz -d broken.xz
#   broken.xz is not a file xz can unpack
#   $ xz c.log.xz
#   c.log.xz already ends in .xz, so xz skips it
#   $ xz old
#   old is a folder, so xz skips it
#   $ xz link
#   link is a link, and xz skips those without -f
#   $ xz hard
#   hard has a second name, and xz skips such files without -f
#   $ xz secret nofile
#   you may not read secret
#   nofile does not exist
#   $ xz --threads=many a.log
#   xz stops with an error: --threads=many is not possible here
#   $ xz -T0 -c a.log > new
#   creates 1 file: new
#   $ xz -l c.log.xz
#   $ xz -t c.log.xz

_owl_unxz() { local un_=1; _owl_xz "$@"; }
_owl_lzma() { local kind_=lzma; _owl_xz "$@"; }
_owl_unlzma() { local un_=1 kind_=lzma; _owl_xz "$@"; }
_owl_xz() {
  _owl_load gzip && _owl_installed || return
  local w un=$un_ only= force= keep= recurse= quiet= single= form=${kind_:-auto} suffix= pass=() odd= follow= ends out T e i p k file sound
  local o= group= groups= look=() order=() deep=() keys=(); local -A now=() had=() hard=() path=()
  if [[ $kind_ ]] && ! [[ $(realpath -- "$(type -P "$cmd")") == */xz ]]; then why="bashowl does not know this version of $cmd"; return; fi
  for w in XZ_DEFAULTS XZ_OPT; do
    _owl_environment "$w" || return
    [[ ${reply[0]} =~ ^[[:space:]]*((-[0-9evq]+|-T[0-9]+|--threads=[0-9]+|--(fast|best|extreme|quiet|verbose))[[:space:]]*)*$ ]] || { why="xz also takes options from $w here"; return; }
  done
  _owl_getopt 'z/compress d/decompress /uncompress t/test l/list k/keep f/force c/stdout /to-stdout /single-stream /no-sparse S:/suffix: /files:: /files0:: F:/format:
    C:/check: /ignore-check /block-size: /block-list: /memlimit-compress: /memlimit-decompress: /memlimit-mt-decompress: M:/memlimit: /memory: /no-adjust T:/threads: /no-sync
    /flush-timeout: e/extreme 0123456789/best /fast /lzma1:: /lzma2:: /x86:: /arm:: /armthumb:: /arm64:: /powerpc:: /ia64:: /sparc:: /riscv:: /delta:: /filters: /filters1:
    /filters2: /filters3: /filters4: /filters5: /filters6: /filters7: /filters8: /filters9: /filters-help q/quiet v/verbose Q/no-warn /robot /info-memory h/help H/long-help V/version' "$@" || { _owl_pack_order "$@"; return; }
  for w in "${flags[@]}"; do
    case $w in
      --compress) un= only=${only#[tl]} ;; --decompress | --uncompress) un=1 only=${only#[tl]} ;; --test) un=1 only=t ;; --list) un=1 only=l ;;
      --stdout | --to-stdout) single+=c ;; --keep) keep=1 ;; --force) force=1 ;; --no-warn) quiet=1 ;; --single-stream) single+=s ;;
      --suffix=*) suffix=${w#*=}; [[ ! $suffix || $suffix == */* ]] && { _owl_fails "$cmd stops with an error: a suffix cannot be ${suffix:-empty}"; return; } ;;
      --files*) why="$cmd reads names from ${w#*=} here, and that is not covered yet"; return ;;
      --format=*) form=${w#*=}; [[ $form == alone ]] && form=lzma; [[ $form == raw ]] && { why="--format=raw is not covered yet"; return; }; pass+=("$w") odd=1 ;;
      --long-help | --filters-help | --info-memory | --help | --version) break ;;
      --best | --fast | --extreme | --quiet | --verbose) ;;
      *) pass+=("$w") odd=1 ;;
    esac
  done
  if [[ $odd ]] && ! _owl_xz_knows; then return; fi
  [[ $w == --@(long-help|filters-help|info-memory|help|version) ]] && { args=(); return; }
  if [[ ! $only && $single == *c* ]]; then only=c; elif [[ ! $only && $single == *s* ]]; then why="not every xz does the same with --single-stream here"; return; fi
  (( ${#args[@]} )) || args=(-)
  if [[ $only ]]; then _owl_pack_reads "$cmd" "${pass[@]}"; [[ $quiet && $last == fail ]] && last=maybe; return; fi      # with -Q, a warning is no error
  _owl_pack_start || return
  [[ $form == auto && ! $un ]] && form=xz
  case $form in xz) ends='.xz .txz' ;; lzma) ends='.lzma .tlz' ;; esac; [[ $un ]] && ends='.xz .txz .lzma .tlz .lz'
  follow=$force$keep
  if [[ $keep && ! $force ]]; then
    for p in "${args[@]}"; do [[ -L $p || ${hard[$p]} || -u $p || -g $p || -k $p ]] && { w=$(command xz --version 2>/dev/null); [[ $w == *' 5.2.'[0-5]* ]] && { why="with -k, some builds of this old xz skip files such as $p"; return; }; break; }; done
  fi
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} e=
    _owl_pack_is "$p" "$k"
    _owl_pack_source "$follow" || { [[ $why ]] && return; continue; }
    if [[ ! $follow ]]; then
      if [[ -u $p || -g $p ]]; then _owl_fails "$p runs with the rights of its owner or group, and $cmd skips such files without -f"; continue; fi
      _owl_pack_plain || continue
    fi
    for w in $ends; do [[ ${p##*/} == ?*"$w" ]] && { e=$w; break; }; done
    [[ ! $e && $suffix && ${p##*/} == ?*"$suffix" ]] && e=$suffix
    [[ $e == .lz && $suffix != .lz ]] && { w=$(command xz --long-help 2>/dev/null); [[ $w == *lzip* ]] || e=; }
    if [[ $un ]]; then
      [[ $e ]] || { _owl_fails "$p does not end in .xz, so $cmd skips it"; continue; }
      out=${p%"$e"}; [[ $e == .t[xl]z && $e != "$suffix" ]] && out+=.tar
    else
      [[ $e ]] && { _owl_fails "$p already ends in $e, so $cmd skips it"; continue; }
      out=$p${suffix:-.$form}
    fi
    _owl_pack_is "$out" "${k%/*}/${out##*/}"
    if [[ $T && $T != new && ! $force ]]; then _owl_fails "$out exists, so $cmd leaves it alone"; continue
    elif [[ $T == d ]]; then _owl_fails "$out is a folder, so $cmd leaves $p"; continue; fi
    _owl_pack_put || return
    (( ! me )) || { _owl_load chmod && ! _owl_member "$(stat -L -c %g -- "$p")" && group=1; }   # xz then can't give the new file the same group, and warns
  done
  _owl_pack_end "$cmd" -t "${pass[@]}"
  [[ ( $quiet && $last == fail ) || ( $group && $last == ok ) ]] && last=maybe
}
_owl_xz_knows() { # lets the real one read these options, with nothing to do. Most take a value, and not every version knows all of them
  local w run=(-zc); [[ $un ]] && run=(--info-memory)
  XZ_OPT='' XZ_DEFAULTS='' timeout -s KILL .3 "$cmd" "${pass[@]}" "${run[@]}" &>/dev/null </dev/null && return
  for w in "${pass[@]}"; do XZ_OPT='' XZ_DEFAULTS='' timeout -s KILL .3 "$cmd" "$w" "${run[@]}" &>/dev/null </dev/null || { _owl_fails "$cmd stops with an error: $w is not possible here"; return 1; }; done
  _owl_fails "$cmd stops with an error: these options do not go together"; return 1
}
END_OF_THIS_PART
cat > "$1/zip.bash" <<'END_OF_THIS_PART' || return
# zip: packs files into an archive, or adds them to one. Asks the real zip with -sf which files it would take
# kind: 1
# options: -0, -9, -b old, -db, -dc, -dd, -dg, -ds 1m, -du, -dv, -D, -e, -fd, -fz, -fz-, -g, -j, -k, -l, -ll, -MM, -n .png, -nw, -p, -P x,
#     -q, -r, -RE, -s 0, -sb, -sc, -sd, -sf, -so, -sv, -t 2001-01-01, -tt 2099-01-01, -T, -u, -UN=warn, -v, -ws, -X, -X-, -y, -Z store, -O new,
#     -h, -h2, -L, -?, --quiet, --recurse-paths, --junk-paths, --symlinks, --update, --output-file=new, --help
# declined: -A, -c, -DF, -F, -FF, -FI, -FS, -J, -lf log, -o, -s 1m, -sp, -TT ./x.sh, -U, -z, -@
# folder: mkdir -p web/img old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo '<p>' > web/index.html; echo png > web/img/logo.png; zip -q old.zip a.log; zip -q full.zip a.log b.log; cp full.zip two.zip; ln two.zip same.zip; echo 7 > secret; chmod 0 secret; echo no > no.zip; echo 1 > 'my file'
# examples:
#   $ zip new a.log b.log
#   creates 1 file: new.zip
#   $ zip -r web.zip web
#   creates 1 file: web.zip
#   $ zip old.zip b.log
#   changes what is in 1 file (170 B): old.zip
#   $ zip -u old a.log
#   zip has nothing to do here
#   $ zip -d full b.log
#   changes what is in 1 file (319 B): full.zip
#   takes out of it: b.log
#   $ zip -d full.zip nofile
#   nofile is not in full.zip
#   zip has nothing to do here
#   $ zip -rm web web
#   deletes 2 files and 2 folders (8 B): web/index.html  web/img/logo.png  web/img  web
#   creates 1 file: web.zip
#   the archive holds what was in the old files
#   $ zip -m new a.log "my file" nofile
#   deletes 2 files (12 B): a.log  my file
#   creates 1 file: new.zip
#   nofile does not exist
#   the archive holds what was in the old files
#   $ zip -rm new web -x "*.png"
#   deletes 1 file (4 B): web/index.html
#   creates 1 file: new.zip
#   the archive holds what was in the old files
#   $ zip full --out copy
#   creates 1 file: copy.zip
#   $ zip full.zip a.log -O old.zip
#   overwrites 1 file (170 B): old.zip
#   $ zip new nofile
#   nofile does not exist
#   zip has nothing to do here
#   $ zip no/x a.log
#   there is no folder no, so zip cannot write no/x.zip
#   $ zip no.zip a.log
#   zip stops with an error: Zip file structure invalid (no.zip)
#   $ zip -m new secret
#   no preview: you may not read secret, and zip then leaves some files where they are
#   $ zip -r - web > x.zip
#   creates 1 file: x.zip
#   $ cat a.log | zip new -
#   creates 1 file: new.zip
#   $ find . | zip new -@
#   no preview: zip reads names from its input here, and those are only known once it runs
#   $ zip -Y new a.log
#   zip stops with an error: it does not know -Y

# Every option of zip 3.0: its letters, its long name, and then r for a word that follows, l for several, and n when a dash after it means no
_owl_zip_all='0/store 1/compress-1 2/compress-2 3/compress-3 4/compress-4 5/compress-5 6/compress-6 7/compress-7 8/compress-8 9/compress-9 A/adjust-sfx b/temp-path/r
c/entry-comments d/delete db/display-bytes/n dc/display-counts/n dd/display-dots/n dg/display-globaldots/n ds/dot-size/r du/display-usize/n dv/display-volume/n D/no-dir-entries
DF/difference-archive e/encrypt F/fix FF/fixfix FI/fifo/n FS/filesync f/freshen fd/force-descriptors fz/force-zip64/n g/grow h/help H/help ?/help h2/more-help i/include/l j/junk-paths
J/junk-sfx k/DOS-names l/to-crlf ll/from-crlf lf/logfile-path/r la/log-append/n li/log-info/n L/license m/move mm/- MM/must-match n/suffixes/r nw/no-wild o/latest-time O/output-file/r
p/paths P/password/r q/quiet r/recurse-paths R/recurse-patterns RE/regex s/split-size/r sp/split-pause sv/split-verbose sb/split-bell sc/show-command sd/show-debug sf/show-files/n
so/show-options su/show-unicode/n sU/show-just-unicode/n t/from-date/r tt/before-date/r T/test TT/unzip-command/r u/update U/copy-entries UN/unicode/r v/verbose -/version
ws/wild-stop-dirs x/exclude/l X/strip-extra/n y/symlinks z/archive-comment Z/compression-method/r @/names-stdin'

_owl_zip() {
  _owl_load gzip && _owl_installed || return
  local w v o e i=0 all pass=() names=() plain= gone= del_= fresh= grow= deep= flat_= test_= out= show= ask= dated= temp= whole= pass_= short= f to nm=() total=0 action= says=() err= N=
  for w in ZIPOPT ZIP; do _owl_environment "$w" || return; [[ ${reply[0]} ]] && { why="zip also takes options from $w here"; return; }; done
  _owl_pack_all "$@" || return; all=("${reply[@]}"); args=()
  (( ${#all[@]} )) || { [[ $stdin ]] && last=unknown; return; }
  [[ ${#all[@]} -eq 1 && ${all[0]} == -v ]] && return
  while (( i < ${#all[@]} )); do                                            # zip takes options anywhere before a --
    w=${all[i++]}
    if [[ $plain || $w != -?* ]]; then names+=("$w"); continue; fi
    if [[ $w == -- ]]; then
      (( ${#names[@]} )) || { _owl_fails "zip stops with an error: -- cannot stand before the name of the archive"; return; }; plain=1; continue
    fi
    if [[ $w == --* ]]; then
      v=; [[ $w == *=* ]] && v==${w#*=}; w=${w%%=*}; N=; [[ $w == *- ]] && N=- w=${w%-}; e=
      for o in $_owl_zip_all; do o=${o#*/}; [[ ${o%%/*} == "${w#--}" ]] && { e=$o; break; }; [[ $o == "${w#--}"* && $e != "$o" ]] && e=${e:+!}$o; done
      [[ $e && $e != '!'* ]] || { _owl_fails "zip stops with an error: it does not know $w"; return; }
      _owl_zip_takes "${e%%/*}" "${e#*/}" || return
    else
      w=${w#-}
      while [[ $w ]]; do
        e= N=; for o in $_owl_zip_all; do [[ ${w:0:2} == "${o%%/*}" ]] && { e=$o; break; }; [[ ${w:0:1} == "${o%%/*}" ]] && e=$o; done
        [[ $e && $e != -* ]] || { _owl_fails "zip stops with an error: it does not know -${w:0:1}"; return; }
        v=${e%%/*} w=${w:${#v}} e=${e#*/}; v=
        [[ $w == -* ]] && N=- w=${w:1}
        if [[ $e == */[rl] ]]; then [[ $N ]] && w=-$w N=; [[ $w ]] && v==${w#=} w=; fi
        _owl_zip_takes "${e%%/*}" "${e#*/}" || return
      done
    fi
  done
  [[ $show == c ]] && { _owl_fails "zip only shows what it was given with -sc, and ends with an error"; return; }
  [[ $show && $gone ]] && { why="even with -sf, -m deletes the files that are the same in the archive"; return; }
  [[ $show ]] && { last=maybe; return; }
  (( ${#names[@]} )) || names=(-)
  f=${names[0]} names=("${names[@]:1}")
  if [[ $f == - ]]; then
    [[ $action$grow$whole ]] && { _owl_fails "zip stops with an error: it cannot do that with an archive that goes somewhere else"; return; }
    [[ $gone ]] && { why="-m with an archive that goes somewhere else is not covered yet"; return; }; [[ $out ]] && why="--out without an archive is not covered yet"
    [[ $why ]] && return; last=maybe; [[ $ask ]] && note+=("it will ask for a password first")
    if [[ $sep == @('&&'|'||') && $redir && ! $ask && ${#names[@]} -gt 0 && " ${names[*]} " != *" - "* ]]; then
      _owl_zip_list || return; note+=("${says[@]:0:2}")
      if (( total )); then last=ok; _owl_zip_read || return; else _owl_fails "zip has nothing to do here"; fi
    fi
    args=("${names[@]}"); return
  fi
  [[ $f ]] || { why="an empty name for the archive is not covered yet"; return; }
  [[ ${f##*/} == *.* ]] || f+=.zip
  to=${out:-$f}; [[ ${to##*/} == *.* ]] || to+=.zip
  (( me == EUID )) || [[ ! -e $f ]] || _owl_read "$f" || { why="you may not read $f, so I cannot look inside"; return; }
  _owl_zip_seen "$f" "$to" || return; [[ $del_ ]] || _owl_zip_seen "${names[@]}" || return
  if [[ ( $action == -f || $action == -u ) && ${#names[@]} -eq 0 && -e $f ]]; then
    [[ $flat_ || $short ]] && { why="$action with ${flat_:-$short} and no names is not covered yet"; return; }
    # then it looks for all the files it has already
    local kept=("${pass[@]}"); pass=(); _owl_zip_list || return; pass=("${kept[@]}")
    (( ${#nm[@]} == total && total <= 1500 )) || { why="there are too many files in $f"; return; }
    _owl_zip_seen "${nm[@]}" || return
    for w in "${nm[@]}"; do [[ $w == *[][*?\\]* ]] && { why="$f has unusual names in it"; return; }; [[ -e $w && ! -d $w ]] && names+=("$w"); done; nm=() total=0
    (( ${#names[@]} )) || { _owl_fails "zip has nothing to do here"; return; }
  fi
  args=("$f" "$to" "${names[@]}")
  if [[ $deep && $action$dated == -[uf-]* ]]; then                          # a > gives a file the time of now, and zip may meet it in a folder
    for (( i = 0; i < ${#redir[@]}; i += 2 )); do
      w=${redir[i+1]}; [[ ${redir[i]} == '>'* && $w != /dev/* ]] || continue
      _owl_expand "$w" || return; [[ -f ${reply[0]} ]] && { why="zip looks at the time of each file, and the > changes that of ${reply[0]}"; return; }
    done
  fi
  (( ${#names[@]} )) || [[ $out ]] || {
    if [[ $test_ ]]; then last=maybe; args=("$f"); else _owl_fails "zip has nothing to do here"; fi; return
  }
  [[ $action == *[uf]* && $gone ]] && { why="with -m, $action also deletes files that are the same in the archive, and that is not covered yet"; return; }
  [[ $gone && ( $dated || $flat_ ) ]] && { why="-m with ${flat_:-$dated} is not covered yet"; return; }
  [[ -L $to && ! -e $to ]] && { why="$to is a broken link"; return; }
  [[ $whole && ( $grow || $del_ ) ]] && { _owl_fails "zip stops with an error: -s does not go together with -d or -g"; return; }
  [[ $whole && ! $out && -e $f ]] && { _owl_fails "with -s, zip cannot change an archive that is there; it needs --out"; return; }
  [[ $test_ && $del_ ]] && { why="with -T, zip changes nothing when -d would leave the archive empty, and that is not covered yet"; return; }
  [[ $test_ && $pass_ ]] && { why="zip itself can crash when -T meets a password, and then it leaves a stray file"; return; }
  if (( ! ${#names[@]} )); then                                             # then --out only makes a copy
    gone=; [[ $dated ]] && { why="--out without names and with $dated is not covered yet"; return; }
  fi
  [[ $whole && $to != *.zip ]] && { why="-s with a name that doesn't end in .zip is not covered yet"; return; }
  _owl_zip_list || { [[ $ask && ! $why ]] && why="zip may ask for a password before it stops: ${note[-1]}"; return; }
  (( ${#says[@]} )) && note+=("${says[@]:0:2}")
  if (( ! total )); then
    [[ " ${pass[*]}" == *" --include="* && ! -e $f ]] && { why="no file fits -i, and zip may then make an empty archive"; return; }
    [[ $test_ && -e $f ]] && { last=maybe note+=("zip only tests $f here"); return; }
    [[ $deep ]] && (( me != EUID )) && { w=$(find -L "${names[@]/#-/./-}" -type d \( ! -readable -o ! -executable \) -print -quit 2>/dev/null); [[ $w ]] && { why="you may not look inside $w"; return; }; }
    [[ $ask ]] && { why="zip has nothing to do here, but it may ask for a password first"; return; }
    _owl_fails "zip has nothing to do here"; return
  fi
  [[ $ask && ( -d $to || $to == */* && ! -d ${to%/*}/ ) ]] && { why="zip cannot write $to, but it may ask for a password first"; return; }
  v=.; [[ $to == */* ]] && v=${to%/*} && v=${v:-/}
  if [[ -d $to ]]; then _owl_fails "$to is a folder, so zip cannot write to it"; return
  elif [[ ! -d $v ]]; then _owl_fails "there is no folder $v, so zip cannot write $to"; return
  elif [[ -e $to && ! -f $to ]]; then why="$to is not a plain file"; return
  elif [[ -e $to ]] && ! _owl_may w "$to"; then _owl_fails "you may not change $to, so zip will stop"; return
  elif ! _owl_may wx "$v"; then
    if [[ $temp || $grow ]]; then why="you may not change what is in $v"; else _owl_fails "you may not put a file in $v, so zip will stop"; fi; return
  fi
  [[ $temp ]] && ! { [[ -d $temp ]] && _owl_may wx "$temp"; } && { why="zip cannot use $temp for its temporary file"; return; }
  [[ $test_ ]] && ! type -P unzip >/dev/null && { why="-T needs unzip, which is not installed here"; return; }
  _owl_zip_read || return
  args=("$f" "$to" "${names[@]}")
  [[ -L $to ]] && { to=$(realpath -- "$to"); to=${to#"$PWD"/}; }
  if [[ ! -e $to ]]; then make+=("$to"); elif [[ $out ]]; then over+=("$to"); else chg+=("$to") what='what is in'; fi
  needs=checked; [[ -e $to ]] && ! _owl_may w "$to" && { why="you may not change $to"; return; }
  if [[ $del_ ]]; then printf -v w '  %s' "${nm[@]:0:5}"; note+=("takes out of it: ${w:2}$( (( total > 5 )) && echo "  and $(( total - 5 )) more")"); fi
  [[ $gone && ! $del_ ]] && { _owl_zip_gone || return; }
  swap[$to]=1
  [[ $ask ]] && note+=("it will ask for a password first")
  return 0
}
_owl_zip_takes() { # long-name kind : notes what an option means, and adds it to what the real zip may see. v has = and its value, w the rest of the letters
  local vals=() k=${2#"$1"}
  case $k in
    r) if [[ $v ]]; then vals=("${v#=}"); else (( i < ${#all[@]} )) || { _owl_fails "zip needs one more word after --$1"; return 1; }; vals=("${all[i++]}"); fi ;;
    l) if [[ $v ]]; then vals=("${v#=}"); else
        (( i < ${#all[@]} )) || { _owl_fails "zip needs one more word after --$1"; return 1; }; vals=("${all[i++]}")
        while (( i < ${#all[@]} )); do [[ ${all[i]} == @ ]] && { (( i++ )); break; }; [[ ${all[i]} == -* ]] && break; vals+=("${all[i++]}"); done
      fi ;;
    *) [[ $v ]] && { _owl_fails "zip stops with an error: --$1 takes no value"; return 1; }
      [[ $N && $k != n ]] && { _owl_fails "zip stops with an error: --$1 cannot have a dash after it"; return 1; } ;;
  esac
  case $1 in
    help | more-help | license | version) return 1 ;;                       # it prints that and stops, whatever comes next
    show-*) [[ $N ]] && { why="--$1- is not covered yet"; return 1; }; case $1 in show-debug) ;; show-command) show=c ;; *) show=${show:-1} ;; esac; return 0 ;;
    adjust-sfx | entry-comments | difference-archive | fix | fixfix | fifo | filesync | junk-sfx | logfile-path | latest-time | split-pause | unzip-command | copy-entries | archive-comment)
      if [[ $1 == filesync ]]; then why="--$1 may leave the archive as it is, and that is not covered yet"; else why="--$1 is not covered yet"; fi; return 1 ;;
    names-stdin) why="zip reads names from its input here, and those are only known once it runs"; return 1 ;;
    -) _owl_fails "zip stops with an error: it does not know -mm"; return 1 ;;
    split-size) [[ ${vals[0]} == @(0|-) ]] || { why="an archive in several parts is not covered yet"; return 1; }; whole=1; return 0 ;;
    delete | update | freshen) [[ $action ]] && { _owl_fails "zip stops with an error: it does only one of -d, -u, -f and -U"; return 1; }; action=-${1:0:1}; [[ $1 == delete ]] && del_=1 ;;
    move) gone=1; return ;;                                                  # never passed on: zip -sf -m really deletes files
    grow) grow=1 ;; junk-paths) flat_=-j ;; DOS-names) short=-k ;; test) test_=1; return ;; output-file) out=${vals[0]} ;; temp-path) temp=${vals[0]}; return 0 ;;
    encrypt) ask=1 pass_=1; return ;; password) pass_=1; [[ ${vals[0]} ]] || { _owl_fails "zip stops with an error: the password is empty"; return 1; }; return 0 ;;
    quiet | verbose | log-append | log-info | display-* | dot-size | split-*) [[ $1 == dot-size ]] && ! [[ ${vals[0]} =~ ^[0-9]{1,6}[kmg]?$ ]] && { why="--dot-size=${vals[0]} is not covered yet"; return 1; }; return 0 ;;
    from-date | before-date) dated=--$1 ;; recurse-paths | recurse-patterns) deep=1 ;;
  esac
  if (( ${#vals[@]} )); then for k in "${vals[@]}"; do pass+=("--$1=$k"); done; else pass+=("--$1$N"); fi
}
_owl_zip_seen() { # names... : with sudo, zip may find a file that you cannot see
  local p; (( me != EUID )) || return 0
  for p in "$@"; do [[ -e $p || -L $p ]] || ! _owl_hidden "$p" || return 1; done; return 0
}
_owl_zip_list() { # which files it would take, or take out, into nm. The real zip says so with -sf, and then stops
  local l code= head= e x=("$f"); [[ $f == -?* ]] && x=("./$f")
  (( ${#names[@]} )) && x+=(-- "${names[@]}")
  while IFS= read -r l; do
    case $l in
      '='*) code=${l#=} ;;
      *"zip warning: name not matched: "*) l=${l##*not matched: }
        [[ $del_ ]] || _owl_zip_seen "$l" || return
        if [[ $del_ ]]; then says+=("$l is not in $f"); elif [[ $l == *[*?[]* ]]; then says+=("nothing matches $l"); else says+=("$l does not exist"); fi ;;
      *"zip error: "*) err=${l##*zip error: } ;;
      "Would "*: | "Archive contains:") head=1 ;;
      "Total "*) total=${l#Total }; total=${total%% *} ;;
      '  '*) [[ $head ]] && nm+=("${l:2}") ;;
    esac
  done < <(timeout -s KILL .25 zip -sf "${pass[@]}" "${x[@]}" 2>&1 </dev/null; printf '\n=%s\n' "$?")
  [[ ! $del_ && "${names[*]}" == *[*?[]* ]] && for e in "${nm[@]}"; do      # a pattern for what is in the archive: a link there can be a folder here, and zip then warns
    [[ $e != */ && -L $e && -d $e ]] && { last=maybe; break; }
  done
  if [[ $code == 137 || $code == 124 ]]; then
    [[ $gone || $action || -e $f || " ${pass[*]}" == *" --"@(include|exclude|from-date|before-date)=* ]] && { why="there are too many files to look through"; return 1; }
    for e in "${names[@]}"; do [[ -e $e ]] && { total=1 nm=() last=maybe; return; }; done; why="there are too many files to look through"; return 1
  elif [[ $code != 0 ]]; then
    if [[ $err == *"Nothing to do"* ]]; then total=0; return; fi
    [[ $err == *"no read permission"* ]] && (( me != EUID )) && { why="you may not read a file that zip reads here"; return 1; }
    _owl_fails "zip stops with an error: ${err:-it ended with $code}"; return 1
  fi
}
_owl_zip_read() { # may it read all of them?
  local p i r shut=; (( ${#names[@]} > 1 )) && for p in "${names[@]}"; do [[ $p == */ && -L ${p%/} ]] && { why="$p is a link to a folder, and zip may take it for two things with one name"; return 1; }; done
  [[ $del_ || ! $deep && ${#names[@]} -eq 0 ]] && return
  for p in "${nm[@]:0:BASHOWL_LIMIT}"; do [[ -e $p || -L $p ]] || p=/$p; [[ -e $p && ! -L $p ]] || continue; _owl_read "$p" && continue; i=$?; shut=$p r=$i; (( i == 2 )) || break; done    # 2: they may and you may not
  [[ $shut ]] || return 0
  [[ $gone ]] && { why="you may not read $shut, and zip then leaves some files where they are"; return 1; }
  [[ $test_ ]] && { why="you may not read $shut, and with -T zip may then change nothing"; return 1; }
  (( r == 2 )) || _owl_fails "you may not read $shut, so zip leaves that out"; return 0
}
_owl_zip_gone() { # -m deletes the files it took, and then the folders that are empty. With -D it takes no folders, and leaves them
  local p q d= files=() dirs=() l=() abs=() x; local -A away=() tried=()
  (( ${#nm[@]} == total )) || { why="the list of files could not be read"; return 1; }
  (( total <= BASHOWL_LIMIT )) || { why="-m with more than $BASHOWL_LIMIT files is not covered yet"; return 1; }
  for p in "${names[@]}"; do [[ $p == /* ]] && abs+=("${p%/}"); [[ $p == - ]] && { why="-m with the name - is not covered yet"; return 1; }; done
  for p in "${nm[@]}"; do                                                   # the archive has the names without a / in front
    for q in "${abs[@]}"; do [[ /${p%/}/ == "$q"/* ]] && { [[ -e $p ]] && { why="$p and /$p are both there"; return 1; }; p=/$p; break; }; done
    if [[ $p == */ ]]; then p=${p%/}; [[ -d $p ]] || { why="zip calls a folder $p, and that could not be found"; return 1; }; dirs+=("$p")
    else [[ -e $p || -L $p ]] && ! [[ -d $p && ! -L $p ]] || { why="zip calls a file $p, and that could not be found"; return 1; }; files+=("$p"); fi
  done
  _owl_once "${files[@]}" || return; files=("${reply[@]}")
  for p in "${keys[@]}"; do away[$p]=1; done
  for p in "${files[@]}"; do [[ $p -ef $to ]] && { why="$to is also among the files it packs"; return 1; }; done
  if (( ${#dirs[@]} )); then
    readarray -d '' -t dirs < <(printf '%s\0' "${dirs[@]}" | LC_ALL=C sort -rzu)
    for p in "${dirs[@]}"; do                                               # what is deepest comes first
      [[ -L $p ]] && continue
      q=$(realpath -- "$p"); [[ ${away[$q]} || $q == "$(realpath -- .)" && $p != . ]] && continue
      [[ $(realpath -m -- "$to") == "$q"/* ]] && continue
      [[ $p == . || $p == */. || $p == .. || $p == */.. ]] && continue
      while IFS= read -r -d '' x; do [[ ${away[$q/$x]} ]] || continue 2; done < <(find "${p/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null)
      _owl_read "$p" || { why="you may not look inside $p"; return 1; }
      away[$q]=1; files+=("$p"); kind[$p]=d
    done
  fi
  (( ! me )) || for p in "${files[@]}"; do                                 # zip only warns about what it cannot delete
    q=$(realpath -s -- "$p"); q=${q%/*}; [[ $p == /* || $q/ != "$PWD"/* ]] || { q=${q#"$PWD"}; q=.$q; }; q=${q:-/}   # they may be able to go on from here, but not get here
    _owl_may wx "$q" && { [[ ! -k $q ]] || _owl_owns "$q" || _owl_owns_name "$p"; } || { why="you may not delete $p, and zip only says so after it has packed it"; return 1; }
  done
  del+=("${files[@]}"); args+=("${files[@]}")
  (( ${#files[@]} )) && note+=("the archive holds what was in the old files")
}
END_OF_THIS_PART
cat > "$1/zstd.bash" <<'END_OF_THIS_PART' || return
# zstd: compresses files. It keeps the old file, unless you add --rm
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -q, -v, -n, -C, -r, -T2, -T0, -M128, -B1000, -19, -1, -h, -H, -V, -o new, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --quiet, --verbose, --rm, --ultra, --long, --long=27, --fast, --fast=3,
#     --adapt, --check, --no-check, --sparse, --no-sparse, --no-progress, --progress, --content-size, --no-content-size, --single-thread,
#     --threads=2, --threads 2, --memory=128MB, --memlimit=128MB, --memlimit-decompress=128MB, --rsyncable, --size-hint=9,
#     --stream-size=9, --compress-literals, --no-compress-literals, --no-dictID, --zstd=strategy=3, --format=zstd,
#     --output-dir-flat old, --output-dir-flat=old, --priority=rt, --auto-threads=logical, --pass-through, --asyncio, --no-asyncio, -b1, -p,
#     --jobsize=1M, --block-size=1M, --target-compressed-block-size=2000, --row-match-finder, --no-row-match-finder, --help, --version
# declined: --train, --train-cover, --train-fastcover, --train-legacy, --patch-from=a.log, --patch-apply=a.log, --filelist=names,
#     --trace=x, --output-dir-mirror=old, --output-dir-flat=new, --exclude-compressed, --rm -c
# folder: mkdir -p old logs; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo old > c.log; zstd -q c.log; echo new > c.log; ln -s a.log link; echo nothing > broken.zst; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; zstd -q --rm web.tar; mv web.tar.zst web.tzst; echo 1 > logs/x; echo 2 > logs/y
# examples:
#   $ zstd a.log
#   creates 1 file: a.log.zst
#   $ zstd -19 --rm a.log "my file"
#   deletes 2 files (12 B): a.log  my file
#   creates 2 files: a.log.zst  my file.zst
#   each new file holds what was in the old one
#   $ zstd c.log
#   overwrites 1 file (17 B): c.log.zst
#   c.log.zst exists, so zstd asks first
#   $ zstd -q c.log
#   c.log.zst exists, so zstd leaves it alone
#   $ zstd -f c.log
#   overwrites 1 file (17 B): c.log.zst
#   $ zstd a.log -o b.log
#   overwrites 1 file (11 B): b.log
#   b.log exists, so zstd asks first
#   $ zstd a.log b.log -o new
#   no preview: not every zstd does the same with several files and -o here
#   $ zstd -f a.log b.log -o new
#   creates 1 file: new
#   all of them go into that one file, one after the other
#   $ zstd -r logs --output-dir-flat=old
#   creates 2 files: old/x.zst  old/y.zst
#   $ zstd -d web.tzst
#   creates 1 file: web.tar
#   $ zstd -d broken.zst
#   broken.zst is not a file zstd can unpack
#   $ zstd c.log.zst
#   creates 1 file: c.log.zst.zst
#   $ zstd old
#   old is a folder, so zstd skips it
#   $ zstd link
#   link is a link, and zstd skips those without -f
#   $ zstd secret nofile
#   you may not read secret
#   nofile does not exist
#   $ cat a.log | zstd -o new
#   creates 1 file: new
#   $ cat a.log | zstd -o b.log
#   b.log exists, so zstd leaves it alone
#   $ zstd -c a.log > b.log
#   overwrites 1 file (11 B): b.log
#   > empties the file first
#   $ zstd -t c.log.zst
#   $ zstd --nope a.log
#   zstd stops with an error: --nope is not possible here

_owl_unzstd() { local un_=1; _owl_zstd "$@"; }
_owl_zstd() {
  _owl_load gzip && _owl_installed || return
  local bench= w v un=$un_ job= force= keep=1 recurse= only= to= into= hush=0 quiet= plain= dict= reads= all pass=() out T e i p k d file sound kept= end=.zst o where
  local look=() order=() deep=() keys=(); local -A now=() had=() hard=() path=()
  _owl_pack_all "$@" || return; all=("${reply[@]}") args=(); i=0
  while (( i < ${#all[@]} )); do
    w=${all[i++]} v=
    if [[ $plain || $w != -?* ]]; then args+=("$w"); continue; fi
    case $w in
      --) plain=1 ;; --list) job=l ;; --compress) un= job= ;; --decompress | --uncompress) un=1 job= ;; --test) job=t ;; --force) force=1 ;; --version | --help) args=(); return ;;
      --quiet) (( hush++ )) ;; --verbose) (( hush-- )) ;; --stdout) only=c to= ;; --keep) keep=1 ;; --rm) keep= ;;
      --ultra | --check | --no-check | --sparse | --no-sparse | --no-progress | --progress | --content-size | --no-content-size | --single-thread | --fast | --adapt | --priority=rt) ;;
      --train* | --trace* | --patch-* | --filelist* | --output-dir-mirror*) why="${w%%=*} is not covered yet"; return ;;
      --exclude-compressed) why="--exclude-compressed is not covered yet"; return ;;
      --max) w=$(command zstd -H 2>/dev/null); [[ $w == *--max* ]] || { _owl_fails "$cmd stops with an error: it does not know --max"; return; } ;;
      --threads | --memlimit-decompress | --memlimit | --memory | --block-size | --split | --jobsize | --maxdict | --dictID | --stream-size | --target-compressed-block-size | \
        --size-hint | --auto-threads) _owl_zstd_next || return; pass+=("$w=$v") ;;
      --output-dir-flat | --output-dir-flat=*) if [[ $w == *=* ]]; then v=${w#*=}; else _owl_zstd_next || return; fi; into=$v; [[ $v ]] || { _owl_fails "$cmd needs the name of a folder after --output-dir-flat"; return; } ;;
      --format=*) v=${w#*=}; end=.${v/#zstd/zst}; [[ $v == gzip ]] && end=.gz; pass+=("$w") ;;
      --*) pass+=("$w") ;;
      *) w=${w#-}
        while [[ $w ]]; do
          v=${w:0:1} w=${w:1}
          case $v in
            [0-9]) w=${w#"${w%%[!0-9]*}"}; [[ $w == [KMG]* ]] && { why="a level such as ${all[i-1]} is not covered yet"; return; } ;;
            [VHh]) args=(); return ;; z) un= job= ;; d) un=1 job= ;; c) only=c to= ;; f) force=1 ;; q) (( hush++ )) ;; v) (( hush-- )) ;; k) keep=1 ;; t) job=t ;; l) job=l ;; r) recurse=1 ;;
            b) job=b bench=1 ;; [nCSp]) ;;
            o | D) if [[ $w == =* ]]; then v=$v${w#=} w=; else k=$v; _owl_zstd_next || return; v=$k$v; fi
              if [[ $v == o* ]]; then to=${v:1} only=; else dict=${v:1}; fi ;;
            [MTBeisP]) [[ $w =~ ^[0-9]*([KMG](iB|B)?)? ]]; k=$BASH_REMATCH; (( ${#k} < 10 )) || { why="-$v$k is not covered yet"; return; }; [[ $v == M ]] && pass+=("-M$k"); w=${w#"$k"} ;;
            *) _owl_fails "$cmd stops with an error: it does not know -$v"; return ;;
          esac
        done ;;
    esac
  done
  [[ $dict ]] && pass+=(-D "$dict") looks=$dict
  (( ${#pass[@]} )) && { _owl_zstd_knows || return; }
  [[ $bench && $job != b ]] && { why="-b with -d or -z measures speed in some versions of zstd, and writes files in others"; return; }
  [[ $job == b ]] && { last=maybe; return; }
  if [[ $only || $job ]]; then
    [[ $only && ! $keep && ! $job ]] && { why="some versions of zstd delete the old file with --rm and -c"; return; }
    only=c; [[ $job ]] && un=1 only=$job; (( ${#args[@]} )) || args=(-); _owl_pack_reads zstd "${pass[@]}"; return
  fi
  [[ $to && $into ]] && { why="-o with --output-dir-flat is not covered yet"; return; }
  if [[ $into ]]; then [[ -d $into ]] || { why="$into is not a folder yet, and not every zstd makes it"; return; }; [[ $into == / ]] || into=${into%/}; fi
  if [[ $to ]]; then
    (( me != EUID )) && [[ ! -e $to ]] && _owl_hidden "$to" && return
    (( ${#args[@]} > 1 )) && [[ -d $to || $to == */* && ! -d ${to%/*}/ ]] && { why="zstd cannot write $to, and some versions ask something first"; return; }
    [[ -L $to && ! -e $to ]] && { why="$to is a broken link, and not every zstd does the same then"; return; }
    [[ -d $to ]] && { _owl_fails "$to is a folder, so $cmd cannot write to it"; return; }
    [[ $to == */* && ! -d ${to%/*}/ ]] && { _owl_fails "there is no folder ${to%/*}, so $cmd cannot write $to"; return; }
    [[ -e $to && ! -f $to || $to == /dev/* ]] && { why="$to is not a regular file"; return; }
  fi
  if (( ! ${#args[@]} )) || [[ "${args[*]}" == - ]]; then _owl_zstd_input; return; fi
  _owl_pack_start || return
  [[ $dict ]] && for p in "${args[@]}"; do [[ $p -ef $dict ]] && { why="zstd stops when it comes to $dict, because that is also its dictionary"; return; }; done
  if [[ $to ]] && (( ${#args[@]} > 1 )); then _owl_zstd_one; return; fi
  w=$into; [[ $to ]] && { w=.; [[ $to == */* ]] && w=${to%/*}/; }
  [[ $w ]] && { where=$(realpath -- "$w"); where=${where%/}; }
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} e=
    _owl_pack_is "$p" "$k"
    if [[ $T == l && ! $force ]]; then note+=("$p is a link, and $cmd skips those without -f"); [[ $recurse ]] && last=maybe; continue; fi
    kept=1; _owl_pack_source 1 || { [[ $why ]] && return; continue; }
    if [[ $to ]]; then out=$to
    elif [[ $un ]]; then
      _owl_zstd_ends "$p" || { [[ $why ]] && return; _owl_fails "$p does not end in .zst, so $cmd skips it"; continue; }
      out=${p%"$e"}; [[ $e == .t* ]] && out+=.tar
    else out=$p$end; fi
    [[ $into ]] && out=${into%/}/${out##*/}
    o=${where-${k%/*}}/${out##*/}
    [[ $o == "$k" ]] && { _owl_fails "$cmd refuses to write over the file it reads"; continue; }
    _owl_pack_is "$out" "$o"
    if [[ ${deep[i]} && $T && ! $into ]] && { [[ ! $un ]] || _owl_zstd_ends "$out"; }; then why="what happens to $out depends on the order of the files in that folder"; return; fi
    [[ $T == l && -d $out ]] && T=d
    case $T in
      d) (( ${#args[@]} > 1 )) && { why="$out is a folder, and some versions of zstd then crash before they come to the other files"; return; }
        _owl_fails "$out is a folder, so $cmd leaves $p"; continue ;;
      [flo])
        [[ $out -ef $p ]] && { why="$out and $p are the same file"; return; }
        [[ $T == o || ! -e $out ]] && { why="$out is not a regular file, and not every zstd does the same then"; return; }
        _owl_may r "$out" || { why="you may not read $out, and some versions of zstd then leave it alone"; return; }
        [[ $force ]] || _owl_zstd_asks "$out" || { [[ $why ]] && return; continue; } ;;
    esac
    _owl_pack_put || return
  done
  [[ $kept || ${#args[@]} -eq 0 ]] || { last=fail; [[ $recurse ]] && last=maybe; }
  [[ $recurse && $last == ok && ${#order[@]} -eq 0 ]] && last=maybe           # with nothing to do, some versions wait for input
  _owl_pack_end "$cmd" -tq "${pass[@]}"
}
_owl_zstd_next() { # v becomes the word after an option
  (( i < ${#all[@]} )) || { _owl_fails "$cmd needs one more word after $w"; return 1; }
  v=${all[i++]}; [[ $v != -* ]] || { _owl_fails "$cmd stops with an error: after $w comes $v, which starts with a dash"; return 1; }
}
_owl_zstd_ends() { # name : e becomes the ending zstd knows it by, if any
  for e in .zst .tzst .gz .tgz .lzma .xz .txz .lz4 .tlz4; do
    [[ ${1##*/} == ?*"$e" ]] || continue; [[ $e == *zst ]] && return
    reads=${reads:-$(command zstd -H 2>/dev/null)}; case $e in .gz | .tgz) e=gzip$e ;; .lzma) e=lzma$e ;; *xz) e=xz$e ;; *) e=lz4$e ;; esac
    [[ $reads == *"--format=${e%.*}"* ]] && { e=.${e#*.}; return; }; break                   # Fedora's reads only its own files
  done; e=
  [[ ${1##*/} == .@(t|)@(zst|gz|lzma|xz|lz4) ]] && why="a name such as $1 is not covered yet"
  [[ $1 == *.zstd ]] && why="not every zstd knows the ending .zstd"; return 1
}
_owl_zstd_asks() { # name : it is there already
  if (( hush > 0 )); then _owl_fails "$1 exists, so $cmd leaves it alone"; return 1; fi
  [[ $stdin && $stdin != /dev/null ]] || [[ $prev == @('|'|'|&') ]] && { why="$1 exists, and $cmd takes what it reads as the answer"; return 1; }
  [[ $stdin ]] && { _owl_fails "$1 exists, so $cmd leaves it alone"; return 1; }
  note+=("$1 exists, so $cmd asks first"); last=maybe
}
_owl_zstd_input() { # packs what comes in. Only with -o does that end up in a file
  if [[ ! $to ]]; then _owl_pack_input; return; fi; last=unknown
  [[ $stdin || $force ]] || { _owl_fails "$cmd needs a name, or something to read"; return; }
  [[ $un ]] && { why="what $cmd unpacks comes from somewhere else, so it is only known once it runs"; return; }
  args=("$to")
  if [[ ! -e $to ]]; then make+=("$to"); elif [[ $force ]]; then over+=("$to"); swap[$to]=1; else _owl_fails "$to exists, so $cmd leaves it alone"; fi
}
_owl_zstd_one() { # -o with several files: all go into one
  [[ $force && $keep ]] || { why="not every zstd does the same with several files and -o here"; return; }
  for p in "${args[@]}"; do
    [[ $p == "$to" || $p -ef $to ]] && { why="$to is also among the files $cmd reads"; return; }
    [[ -f $p ]] && _owl_read "$p" || { why="$p cannot be read, and then $to holds only the others"; return; }
    look+=("$p")
  done
  keep=1 out=$to p=$to now[$to]=new order=("$to") path[$to]=$to; [[ -e $to ]] && had[$to]=1
  [[ $un ]] || look=()
  _owl_pack_end "$cmd" -tq "${pass[@]}"; note+=("all of them go into that one file, one after the other")
}
_owl_zstd_knows() { # lets the real one read these options, with nothing to do. Most take a value, and not every version knows all of them
  local w; timeout -s KILL .3 "$cmd" -z "${pass[@]}" -qc &>/dev/null </dev/null && return
  for w in "${pass[@]}"; do [[ $w == -D ]] && break; timeout -s KILL .3 "$cmd" -z "$w" -qc &>/dev/null </dev/null || { _owl_fails "$cmd stops with an error: $w is not possible here"; return 1; }; done
  [[ $dict && ! -r $dict ]] && (( me != EUID )) && { why="you may not read $dict"; return 1; }
  [[ $dict ]] && { _owl_fails "$cmd cannot use $dict"; return 1; }
  _owl_fails "$cmd stops with an error: these options do not go together"; return 1
}
END_OF_THIS_PART
cat > "$1/zstdmt.bash" <<'END_OF_THIS_PART' || return
# zstdmt: is zstd, with as many threads as there are processor cores
# kind: 1
# options: -d, -t, -f, -q, -v, -T2, -19, -o new, --rm, --long, --threads=2, --stdout, --force
# declined: --train, --filelist=names
# folder: echo 'GET / 200' > a.log; zstd -q a.log -o b.zst; echo 1 > c; zstd -q c
# examples:
#   $ zstdmt a.log
#   creates 1 file: a.log.zst
#   $ zstdmt -d b.zst
#   creates 1 file: b
#   $ zstdmt --rm -f c
#   deletes 1 file (2 B): c
#   overwrites 1 file (15 B): c.zst
#   the new file holds what was in the old one

_owl_zstdmt() { _owl_load zstd && _owl_zstd "$@"; }
END_OF_THIS_PART
}
file_loader() { cat <<'END_OF_THIS_PART'
# bashowl.bash - shows what a command will do while you type it, before you press Enter.
# To switch it on, add this line to the end of ~/.bashrc and open a new terminal:
#     [ -r /usr/share/bashowl/bashowl.bash ] && . /usr/share/bashowl/bashowl.bash
# To switch it off in one shell: bashowl off

if [[ $- == *i* && -n $BASH_VERSION && ${BASH_VERSINFO[0]} -ge 5 && ${TERM:-dumb} != dumb ]]; then
  _owl_home=${BASH_SOURCE[0]%/*} _owl_loaded=
  if [[ ! -e /dev/fd/0 ]]; then
    echo "bashowl stays off: this system has no /dev/fd" >&2
  else
    for _owl_so in "$_owl_home/bashowl.so" /usr/lib/bashowl/bashowl.so; do
      if [[ ! $_owl_loaded && -r $_owl_so ]] && enable -f "$_owl_so" bashowl 2>/dev/null; then
        _owl_loaded=1; bashowl on "$_owl_home/engine.bash"     # it is only read here, and runs in copies of this shell
      fi
    done
    [[ $_owl_loaded ]] || echo "bashowl stays off: this version of bash cannot load it" >&2
    [[ ! $_owl_loaded || ! ${BLE_VERSION-} ]] || echo "bashowl shows nothing while ble.sh draws the line" >&2
  fi
  unset _owl_home _owl_so _owl_loaded
fi
END_OF_THIS_PART
}
file_ready_made() { base64 -d <<'END_OF_THIS_PART' | gzip -dc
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
END_OF_THIS_PART
}

# ---- Putting it on disk --------------------------------------------------------------------------------

loads() { bash --norc -c 'enable -f "$1/bashowl.so" bashowl' x "$1" 2>/dev/null; }

unpack() { # folder : writes the program there and checks that this bash can load it
  mkdir "$1/rules" && file_rules "$1/rules" && file_commands > "$1/commands.txt" && file_engine > "$1/engine.bash" && file_loader > "$1/bashowl.bash" || return 1
  local cc; cc=$(command -v gcc || command -v cc || command -v clang)
  if [ -n "$cc" ]; then
    file_c > "$1/bashowl.c"
    "$cc" -std=gnu99 -O2 -fPIC -shared -o "$1/bashowl.so" "$1/bashowl.c" 2>/dev/null && loads "$1" && return
  fi
  [ "$(uname -m)" = x86_64 ] && file_ready_made > "$1/bashowl.so" 2>/dev/null && loads "$1"
}

new_folder() { # a private folder that programs can be loaded from (some systems forbid that in /tmp)
  local base
  for base in "${TMPDIR:-/tmp}" "${XDG_CACHE_HOME:-$HOME/.cache}"; do
    mkdir -p "$base" 2>/dev/null; folder=$(mktemp -d "$base/bashowl-XXXXXX" 2>/dev/null) || continue
    mkdir "$folder/tool" "$folder/practice" && unpack "$folder/tool" && return
  done
  fail "This computer could not load bashowl." \
       "It needs bash 5 or newer, and either a 64-bit PC or a C compiler (on Debian: sudo apt install gcc)."
}

# ---- The practice folder ---------------------------------------------------------------------------------

fill() { yes "$3" 2>/dev/null | head -c "$2" > "$1"; }    # name, size in bytes, a line of text to repeat

sample_files() {
  mkdir -p backup build/tmp photos
  fill draft.txt 412 'A first draft.';         fill notes.txt 5230 'Notes that took all week.'
  fill app.log 8200 'GET /index.html 200';     fill error.log 4100 'could not open the file'
  fill access.log 96000 'visitor 1042 said hello'
  fill backup/app.log 7900 'GET /old.html 200'; fill backup/error.log 3900 'could not open the old file'
  fill build/main.o 12000 'compiled';          fill build/util.o 34000 'compiled'; fill build/tmp/cache 900 'cache'
  fill photos/beach.jpg 240000 'not really a photo'; fill photos/hills.jpg 310000 'not really a photo'
  printf '%s\n' Meera Arjun Zoya Kabir Isha Dev Tara Rohan > names.txt
  printf '%s\n' port=80 host=staging.example.com backup=staging.example.com > app.conf
}

practice() {
  new_folder; ( cd "$folder/practice" && sample_files )
  cat > "$folder/tool/rc" <<END
unset HISTFILE
PS1='\\[\\e[1;34m\\]\\W\\[\\e[0m\\] \$ '
cd '$folder/practice' && . '$folder/tool/bashowl.bash'
cat <<'HELLO'

  This is a practice folder. The files in it are samples, so nothing here can hurt your own.
  Type one of these, and watch the lines under it before you press Enter:

      mv draft.txt notes.txt
      cp *.log backup
      rm -r build
      sed -i 's/staging/www/' app.conf
      sort names.txt > names.txt
      chmod -R 777 .

  Enter really runs the command here. Ctrl-C clears the line. "exit" leaves.

HELLO
END
  bash --noprofile --rcfile "$folder/tool/rc" -i
  say '' "You left the practice shell. Nothing was installed." \
      "The practice folder is $folder. You can delete it whenever you like." \
      "To keep bashowl, run: bash $0 --install"
}

# ---- Keeping it ---------------------------------------------------------------------------------------

install_it() {
  local home=${XDG_DATA_HOME:-$HOME/.local/share}/bashowl f short
  new_folder; mkdir -p "$home" || fail "Could not create $home."
  for f in bashowl.so commands.txt engine.bash bashowl.bash; do   # replace each file in one step: open shells may be using it
    cp "$folder/tool/$f" "$home/.$f.new" && mv -f "$home/.$f.new" "$home/$f" || fail "Could not write to $home."
  done
  # Shells that are open notice the new engine.bash, and stop before they mix the old one with new rules.
  rm -rf "$home/.rules.new" && cp -r "$folder/tool/rules" "$home/.rules.new" && rm -rf "$home/rules" &&
    mv "$home/.rules.new" "$home/rules" || fail "Could not write to $home."
  short=${home/#"$HOME"\//\~/}
  say "bashowl is in $short." '' "To switch it on, run this line and open a new terminal:" '' \
      "    echo '[ -r $short/bashowl.bash ] && . $short/bashowl.bash' >> ~/.bashrc" '' \
      "To remove it, delete that line from ~/.bashrc, and then the folder $short."
}

main() {
  [ "$(uname -s)" = Linux ] || fail "bashowl needs Linux. On Windows it runs inside WSL. On a Mac it does not work yet."
  [ "${BASH_VERSINFO[0]}" -ge 5 ] || fail "bashowl needs bash 5 or newer, and this is bash $BASH_VERSION."
  case ${1-} in
    '') [ -t 0 ] && [ -t 1 ] || fail "Please run this in a terminal: bash try-bashowl.sh"; practice ;;
    --install) install_it ;;
    *) sed -n '2,11s/^# \{0,1\}//p' "$0" ;;
  esac
}
main "$@"
