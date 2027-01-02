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
