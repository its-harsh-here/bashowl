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
extern void *shell_variables, *global_variables, *find_variable(const char *), *bind_variable(const char *, char *, int);
extern int variable_context;
extern char *get_string_value(const char *);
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

/* Reads engine.bash, and the names of the rules in the folder next to it. Only the copies of the shell run any of it, so that its
 * functions never show up in the real one, and a copy opens only the rules it needs. The folder is kept as a full path: with a
 * relative one, "cd" would lead to the rules of somebody else. */
static int read_engine(const char *path) {
  const char *name = strrchr(path, '/'); char *dir = name ? strndup(path, name - path + 1) : strdup("./"), *full = realpath(dir, NULL);
  char *where = NULL, *file = NULL, *text = NULL, *list = NULL; size_t room = 0, size = 0; ssize_t n = -1; int i, rules = 0;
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
  if (!size) { free(full); free(file); free(text); free(list); return 0; }
  free(home); free(source); free(engine); free(commands);
  home = full; source = file; engine = text; commands = list; seen = st;
  return 1;
}

/* After an update, the engine we hold and the rules on disk may no longer belong together. */
static int outdated(void) {
  struct stat st;
  return stat(source, &st) || st.st_ino != seen.st_ino || st.st_size != seen.st_size || st.st_mtim.tv_sec != seen.st_mtim.tv_sec || st.st_mtim.tv_nsec != seen.st_mtim.tv_nsec;
}

/* Cheap check, so that most lines never start a worker at all. */
static int listed(const char *w, size_t len) {
  char name[NAME_MAX + 3];
  if (!len || len > NAME_MAX) return 0;
  snprintf(name, sizeof name, "/%.*s/", (int)len, w);
  return strstr(commands, name) != NULL;
}

static int worth_a_look(const char *s) {
  if (strchr(s, '>')) return 1;
  while (commands && *s) {
    size_t n; const char *slash, *w;
    s += strspn(s, " \t;&|(\\");
    n = strcspn(s, " \t;&|()");
    for (w = s, slash = s; slash < s + n; slash++) if (*slash == '/') w = slash + 1;
    if (s[n] && listed(w, s + n - w)) return 1;
    s += n; if (*s) s++;
  }
  return 0;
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

/* Expands one word in the scope of the prompt, so that "rm $i" means your $i and not one of the engine's. */
static int expand(const char *word) {
  static long blanks; long i = 0; int verdict, depth = variable_context;
  void *scope = shell_variables, *reply, *empty; WORD_LIST *l = NULL; char blank[140] = "";
  shell_variables = global_variables; variable_context = 0; setifs(find_variable("IFS"));
  if (!(verdict = vet(word, blank, sizeof blank))) l = expand_words(make_word_list(make_word(word), NULL));
  shell_variables = scope; variable_context = depth; setifs(find_variable("IFS"));
  if (verdict || !(reply = find_variable("reply"))) return verdict ? verdict : 1;
  if (*blank && (empty = find_variable("empty"))) bind_array_element(empty, blanks++, blank, 0);
  for (; l; l = l->next) bind_array_element(reply, i++, l->word->word, 0);
  return 0;
}

static int decline(const char *why) { printf("%sno preview: %s%s\n", find_variable("OWL_PLAIN") ? "" : "d\t", why, find_variable("OWL_PLAIN") ? "" : "\n="); fflush(stdout); return 0; }

/* Runs in the copy. The copy must never run the user's traps, or trip over options such as "set -e". */
static int run_engine(const char *line) {
  static const char off[] = "euxv"; char **t = history_tokenize(line); long i;
  function_trace_mode = error_trace_mode = 0;       /* so that the next line drops every trap */
  restore_original_signals(); without_job_control(); subshell_environment = 0x8;
  strict = unbound_vars_is_error; expand_aliases = 0;   /* aliases in the line are already resolved; ours must not change */
  for (i = 0; off[i]; i++) change_flag(off[i], '+');
  void *words = make_new_array_variable(copy("OWL_TOK"));
  for (i = 0; t && t[i]; i++) bind_array_element(words, i, t[i], 0);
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
    fprintf(stderr, "bashowl stays off: %s or the folder rules next to it is missing or damaged\n", args->next->word->word); return 1;
  }
  if (!strcmp(verb, "on")) { rl_getc_function = on_wait; rl_deprep_term_function = on_finish; enabled = 1; return 0; }
  if (!strcmp(verb, "off")) { off(); return 0; }
  if (!strcmp(verb, "status")) { printf("bashowl is %s\n", !enabled ? "off" : ble() ? "on, but can't show anything while ble.sh draws the line" : "on"); return 0; }
  if (!strcmp(verb, "expand") && args->next) return expand(args->next->word->word);   /* used by the engine */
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
[[ $BASHOWL_LIMIT =~ ^[1-9][0-9]{0,8}$ ]] || BASHOWL_LIMIT=5000      # stop counting after this many files

# ---- 1. Reading words -----------------------------------------------------------------------------

# Expands one word into reply. Sets why and fails when that is not possible.
_owl_expand() {
  reply=(); bashowl expand "$1"
  case $? in
    0) return 0 ;; 2) why=quiet ;;                                    # a quote is still open: wait for more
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
# already expanded. SHORT is as in getopt, "cm:v". LONG names the letter each long option stands for, "mode/m: verbose/v context/Z::".
# opts gets the letters in the order they were given, val[x] the word that came with x, and args the rest.
_owl_options() {
  local s=$1 l=$2 w f k h only= need=; shift 2; args=() opts= val=()
  for w in "$@"; do
    if [[ $need ]]; then val[$need]=$w need=
    elif [[ $only || $w != -?* ]]; then args+=("$w")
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
_owl_fails() { note+=("$1"); last=fail; }                              # the command would end with an error
_owl_hidden() { # a name that seems not to be there: or may you only not look? Then nobody knows
  local d=$1; while [[ ! -e $d && $d == */* ]]; do d=${d%/*}; [[ -d ${d:-/} && ! -x ${d:-/} ]] && { why="you may not look inside ${d:-/}"; return; }; done
  return 1
}
_owl_missing() { # a name that is not there: is it a pattern that matched nothing?
  _owl_hidden "$1" && return
  if [[ ! $1 ]]; then _owl_fails "an empty name does not exist"; elif [[ $1 == *[*?[]* ]]; then _owl_fails "nothing matches $1"; else _owl_fails "$1 does not exist"; fi
}
_owl_empty() { [[ -z $(find "$1" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null) ]]; }

# Lists everything under the given paths into found, stopping at the limit. With flat set, only the paths themselves.
_owl_under() {
  local a=() t s p; found=()
  for p in "$@"; do [[ $p == -* ]] && p=./$p; a+=("$p"); done
  (( ${#a[@]} )) || return 0
  while IFS=$'\t' read -r -d '' t s p; do
    [[ $p ]] || { more=1; continue; }                                 # find could not read everything
    (( ${#found[@]} >= BASHOWL_LIMIT )) && { more=1; break; }
    found+=("$p"); kind[$p]=$t; size[$p]=$s
  done < <(find "${a[@]}" ${flat:+-maxdepth 0} -printf '%y\t%s\t%p\0' 2>/dev/null || printf 'x\t0\t\0')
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

# ---- 2. What each command would do ------------------------------------------------------------------
# That is in rules/NAME.bash, one file for each command, and it is read only when that command is in the line.
# Its function _owl_NAME fills: del, over, make, chg, moved (paths) and warn, note (sentences).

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
  local p d in=("${del[@]:n[0]}" "${make[@]:n[2]}" "${moved[@]:n[4]}") self=(); local -A seen=()
  case $needs in
    folder) in+=("${over[@]:n[1]}" "${chg[@]:n[3]}") ;;
    checked) self=("${over[@]:n[1]}") ;;
    *) self=("${over[@]:n[1]}" "${chg[@]:n[3]}") ;;
  esac
  for p in "${self[@]}"; do
    [[ -w $p ]] && continue
    if [[ $needs == either ]]; then in+=("$p"); else why="you may not change $p"; return; fi
  done
  for p in "${in[@]}"; do
    p=${p%"${p##*[!/]}"}; d=.; [[ $p == */* ]] && d=${p%/*} && d=${d:-/}
    if [[ ! ${seen[$d]} ]]; then
      seen[$d]=1; [[ -d $d && ! ( -w $d && -x $d ) ]] && { [[ $d == . ]] && d="this folder"; why="you may not change what is in $d"; return; }
    fi
    [[ -k $d && ( -e $p || -L $p ) && ! -O $p && ! -O $d ]] && { why="$p belongs to someone else"; return; }
  done
}

# ---- 3. Walking the line --------------------------------------------------------------------------------

_owl_mark() { local i; for (( i = ${#ways[@]}; i < ${#chg[@]}; i++ )); do ways[i]=$what; done; }   # each name in chg keeps its own what
_owl_count() { count=$(( ${#del[@]} + ${#over[@]} + ${#make[@]} + ${#chg[@]} + ${#moved[@]} + ${#warn[@]} )); }

_owl_command() { # separator words... : one command from the line
  local sep=$1 cmd= neg= dead= before count n words=() redir=() m opened=() how=() w i rule asks= stdin= needs= unnamed= outside= alien=; shift
  (( $# )) || return
  _owl_count; before=$count; n=(${#del[@]} ${#over[@]} ${#make[@]} ${#chg[@]} ${#moved[@]} ${#warn[@]} ${#note[@]})
  [[ $prev == @('|'|'|&') ]] && stdin=/dev/null                           # where its input comes from, if not from the terminal
  while (( $# )); do
    case $1 in
      '>' | '>|' | '>>' | [0-9]'>' | [0-9]'>|' | [0-9]'>>' | '<' | [0-9]'<') [[ $1 == ?(0)'<' ]] && stdin=$2; redir+=("${1#[0-9]}" "$2"); shift ;;
      '&>') if [[ $2 == '>' ]]; then redir+=('>>' "$3"); shift; else redir+=('>' "$2"); fi; shift ;;
      '>&') [[ $2 == [0-9-]* ]] || redir+=('>' "$2"); shift ;;
      '<<<') stdin=/dev/null; shift ;;
      [0-9]'<&'*) why="$1 is not covered yet"; return ;;
      '<<' | '<<-' | '<>') why=quiet; return ;;
      [0-9]'>&'[0-9-]*) ;;
      '(' | ')') why="brackets are not covered yet"; return ;;
      *) words+=("$1") ;;
    esac
    shift
  done
  set -- "${words[@]}"
  while (( $# )); do
    if [[ $1 == @(sudo|doas|env) ]]; then
      [[ $2 == -* ]] && { why="$1 $2 is not covered yet"; return; }
      [[ $1 != env ]] && root=1 sudo=1; outside=$1; shift
    elif [[ $1 == builtin ]]; then
      shift; [[ $1 == -- ]] && shift; (( $# )) || break
      _owl_expand "$1" || return; [[ $'\n'$(compgen -b)$'\n' == *$'\n'"${reply[0]}"$'\n'* ]] || { alien=${reply[0]}; set --; break; }
    elif [[ $1 == @(command|nohup|time|!) ]]; then [[ $1 == '!' ]] && neg=1; [[ $1 == nohup ]] && stdin=/dev/null outside=$1; shift
    elif [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*\+?= ]]; then
      (( $# == 1 )) && [[ $sep != '|' ]] && frozen="an earlier part of this line sets a variable first"; shift
    else break; fi
  done
  if [[ $1 == @(for|while|until|if|then|else|elif|fi|do|done|case|esac|select|function|'{'|'}'|'[[') ]]; then why="loops and conditions are not covered yet"; return; fi
  while (( $# )) && [[ ! $cmd ]]; do                                        # $x can be empty, or hold several words: x="rm -f"
    _owl_expand "$1" || return; shift; (( ${#reply[@]} )) || continue
    cmd=${reply[0]##*/}; [[ $cmd ]] || break; reply=("${reply[@]:1}"); set -- "${reply[@]@Q}" "$@"
  done
  if [[ $frozen ]] && { _owl_knows "$cmd" || (( ${#redir[@]} )); }; then why=$frozen; return; fi
  [[ "${words[*]}" =~ \$\{[^}]*=|\$(\(\(|\[).*(=|\+\+|--) || $cmd == printf && "$*" == *-v* ]] && frozen="an earlier part of this line sets a variable first"
  last=unknown args=(); [[ $alien ]] && _owl_fails "$alien is not built into bash, so builtin will refuse"
  if [[ $cmd ]] && { [[ $mine == *" $cmd "* ]] || declare -F -- "$cmd" >/dev/null; }; then
    _owl_knows "$cmd" && { why="$cmd is a function of your own here"; return; }
    frozen="an earlier part of this line runs a function first"
  else
    case $cmd in
      cd)
        _owl_words "$@" || return; reply=("${flags[@]}" "${args[@]}")
        (( ${#reply[@]} )) || reply=("$HOME")                              # also for cd $x, when x is empty
        if [[ $outside ]]; then
          if type -P cd >/dev/null; then last=ok; else _owl_fails "cd is built into bash, so $outside cannot run it"; fi
        elif [[ $sep == @('|'|'&'|'|&') ]]; then :
        elif builtin cd -- "${reply[0]}" &>/dev/null; then last=ok
        elif [[ -d ${reply[0]} ]]; then _owl_fails "you may not open ${reply[0]}"
        else _owl_fails "there is no folder ${reply[0]}"; fi ;;
      true | : | echo | printf) last=ok ;;
      false) last=fail ;;
      export | declare | typeset | local | readonly | read | mapfile | readarray | unset | eval | source | . | set | shopt | pushd | popd | let | trap | exec | alias | unalias | getopts | umask)
        frozen="an earlier part of this line changes the shell first" ;;
      *) if _owl_knows "$cmd"; then _owl_load "$cmd" || return; rule=_owl_${cmd//[!a-zA-Z0-9_]/_} last=ok; $rule "$@"; fi ;;
    esac
  fi
  [[ ! $why && ! $root ]] && (( EUID )) && { _owl_allowed; [[ ! $why && $rule ]] && declare -F "${rule}_allowed" >/dev/null && "${rule}_allowed"; }
  [[ $why ]] && return
  [[ $neg ]] && case $last in ok) last=fail ;; fail) last=ok ;; esac
  _owl_mark; m=(${#del[@]} ${#over[@]} ${#make[@]} ${#chg[@]} ${#moved[@]} ${#warn[@]} ${#note[@]})
  for (( i = 0; i < ${#redir[@]}; i += 2 )); do _owl_redirect "${redir[i]}" "${redir[i+1]}"; [[ $why || $dead ]] && return; done
  _owl_count; (( count > before )) && (( steps++ ))
}

_owl_redirect() { # operator word
  local op=$1 w=$2 d p k keys=()
  [[ $w ]] || return; _owl_expand "$w" || return
  (( ${#reply[@]} == 1 )) || { why="$w is not a single file name"; return; }
  w=${reply[0]}
  if [[ $op == '<' ]]; then
    if [[ ! -e $w ]]; then                                                 # unless an earlier > has just made it
      _owl_once "$w" "${opened[@]}" || return; for p in "${keys[@]:1}"; do [[ $p == "${keys[0]}" ]] && return; done; _owl_dead "$w does not exist"
    elif [[ ! -r $w ]]; then _owl_dead "you may not read $w${root:+, and sudo does not cover the < part}"; fi
    return
  fi
  if [[ -d $w ]]; then _owl_dead "$w is a folder"; return; fi
  [[ -c $w || -b $w || -p $w || $w == /dev/* ]] && return
  if [[ $w == */* && ! -d ${w%/*}/ ]]; then _owl_dead "there is no folder ${w%/*}"; return; fi
  if [[ -L $w ]]; then [[ -e $w ]] || { why="$w is a broken link"; return; }; w=$(realpath -- "$w"); w=${w#"$PWD"/}; fi
  d=.; [[ $w == */* ]] && d=${w%/*} && d=${d:-/}
  if [[ -e $w && ! -w $w || ! -e $w && ! ( -w $d && -x $d ) ]]; then     # bash opens the file, before sudo even starts
    _owl_dead "you may not write to $w${root:+, and sudo does not cover the $op part}"; return
  fi
  _owl_knows "$cmd" || args=()
  _owl_once "$w" "${opened[@]}" "${args[@]}" || return; k=${keys[0]}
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
  else over+=("$w"); note+=("> empties the file first"); fi
}
_owl_dead() { # reason : bash cannot open the file, so the whole command never starts
  del=("${del[@]:0:n[0]}" "${del[@]:m[0]}") over=("${over[@]:0:n[1]}" "${over[@]:m[1]}") make=("${make[@]:0:n[2]}" "${make[@]:m[2]}") chg=("${chg[@]:0:n[3]}" "${chg[@]:m[3]}") ways=("${ways[@]:0:n[3]}" "${ways[@]:m[3]}")
  moved=("${moved[@]:0:n[4]}" "${moved[@]:m[4]}") warn=("${warn[@]:0:n[5]}" "${warn[@]:m[5]}") note=("${note[@]:0:n[6]}" "${note[@]:m[6]}")
  _owl_fails "$1, so ${cmd:-this} will not run"; dead=1
}

_owl_main() {
  local seg=() args=() flags=() reply=() found=() del=() over=() make=() chg=() ways=() moved=() warn=() note=() empty=() old=() new=()
  local -A kind=() size=()
  local w IFS=$' \t\n' mine=                                         # words are still split with your own IFS
  for w in find stat diff sed tar git lsblk realpath ps pgrep command_not_found_handle; do
    declare -F "$w" >/dev/null && { mine+=" $w "; unset -f "$w"; }    # look things up with the real tools
  done
  local why= what= sudo= flat= more=0 lines=0 sample= i n=${#OWL_TOK[@]} steps=0 frozen= root= human= last=ok last_before=ok prev= count i0
  for (( i = 0; i <= n; i++ )); do
    w=${OWL_TOK[i]-;}; [[ $w == '#'* ]] && { i=$n; w=';'; }            # a comment ends the line
    case $w in
      ';' | '&&' | '||' | '|' | '|&' | '&' | ';;' | $'\n')
        if [[ $prev == '&&' && $last == fail ]]; then (( ${#seg[@]} )) && note+=("so the part after && will not run")
        elif [[ $prev == '||' && $last == ok ]]; then :
        elif [[ $prev == @('&&'|'||') && $last == maybe ]]; then why="the part before $prev may end with an error"
        else
          _owl_count; i0=$count; _owl_command "$w" "${seg[@]}"; _owl_count
          [[ $prev == '||' && $last_before == unknown && $count -gt $i0 ]] && note+=("only if the part before || fails")
        fi
        [[ $prev$w == '|&' ]] && (( ! ${#seg[@]} )) && w='|'                 # |& arrives in two pieces
        last_before=$last prev=$w seg=() root=; [[ $why ]] && break ;;
      *) seg+=("$w") ;;
    esac
  done
  _owl_count; (( more && count + ${#note[@]} == 0 )) && [[ ! $why ]] && why="some of these files could not be read"
  (( steps > 1 )) && note+=("each part is judged on your files as they are now")
  (( more )) && [[ $sudo ]] && note+=("this runs with sudo, so there may be more than I can see")
  if (( ${#empty[@]} )) && (( ${#del[@]} + ${#over[@]} + ${#chg[@]} + ${#moved[@]} + ${#warn[@]} )); then warn=("${empty[0]} is empty here" "${warn[@]}"); fi
  _owl_print
  [[ $OWL_PLAIN ]] || printf '=\n'                                     # tells the plugin that nothing broke on the way
  return 0
}

# ---- 4. The report: one row per line, "colour<tab>text" ------------------------------------------------------

_owl_say() { local t=${2//[$'\n\t']/?}; if [[ $OWL_PLAIN ]]; then printf '%s\n' "$t"; else printf '%s\t%s\n' "$1" "$t"; fi; }
_owl_human() { # bytes -> human
  local b=$1 u=0 d=0 U=(B KB MB GB TB)
  while (( b >= 1000 && u < 4 )); do d=$(( b % 1000 / 100 )); b=$(( b / 1000 )); (( u++ )); done
  if (( u )); then human="$b.$d ${U[u]}"; else human="$b B"; fi
}
_owl_line() { # colour verb path...
  local c=$1 verb=$2 p files=0 dirs=0 bytes=0 ask=() s; shift 2; (( $# )) || return
  for p in "$@"; do
    case ${kind[$p]} in
      d) (( dirs++ )) ;;
      '') if [[ -d $p && ! -L $p ]]; then (( dirs++ )); else (( files++ )); [[ -f $p ]] && ask+=("$p"); fi ;;
      *) (( files++ )); (( bytes += ${size[$p]:-0} )) ;;
    esac
  done
  if (( ${#ask[@]} )); then while read -r s; do (( bytes += s )); done < <(stat -c %s -- "${ask[@]}" 2>/dev/null); fi
  s=$verb; (( more )) && s+=" at least"
  (( files )) && { s+=" $files file"; (( files > 1 )) && s+=s; }
  (( files && dirs )) && s+=" and"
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
    (( more )) && printf 'more\n'
    for w in "${note[@]}"; do printf 'note\t%s\n' "$w"; done; for w in "${warn[@]}"; do printf 'warn\t%s\n' "$w"; done; return
  fi
  [[ $why == quiet ]] && return
  [[ $why ]] && { (( ${#empty[@]} )) && _owl_say r "${empty[0]} is empty here"; _owl_say d "no preview: $why"; return; }
  for w in "${warn[@]}"; do _owl_say r "$w"; done
  _owl_line r deletes "${del[@]}"
  if (( ${#moved[@]} == 2 )); then _owl_say p "moves ${moved[0]} to ${moved[1]}"
  elif (( ${#moved[@]} )); then _owl_say p "moves $(( ${#moved[@]} / 2 )) items to ${moved[1]%/*}/"; fi
  _owl_line r overwrites "${over[@]}"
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
  for w in "${note[@]:0:3}"; do _owl_say d "$w"; done
}
END_OF_THIS_PART
}
file_rules() { # folder : one file for each command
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
    if [[ $t == f && ! $link && ${like[$m,$u,$g]} && ! ${been[$ino]} ]] && [[ -w $p || ${like[$m,$u,$g]} == - ]]; then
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
  elif [[ $me != 0 && $u != "$me" ]]; then (( theirs++ )) || their=$p; new=$old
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
  if [[ $t == f && ${same[$key,$m]} && ( $me == 0 || $u == "$me" ) ]] && (( now[$ino] ? now[$ino] == new : 1 )); then
    been[$ino]=1; [[ $link ]] || (( new & 06000 )) || { like[$sig]=-; (( new != m )) && like[$sig]=$what; }
  fi
  [[ $t == d ]] || return
  w=; if (( ! me )); then [[ $rec && ( $EUID -ne 0 ) && ! ( -r $p && -x $p ) ]] && more=1; return; fi
  if [[ $u == "$me" ]]; then
    (( new & 0100 )) || { if [[ $top ]]; then w=${real[k]}; else w=$(realpath -- "$p"); fi; shut[${w:-/}]=$p; w=1; }
    (( new & 0400 )) || w=2
    [[ $rec ]] || return
    if [[ $w ]]; then
      skip=$p; [[ $w == 1 ]] && _owl_empty "$p" || _owl_fails "$( (( new != old )) && echo "this closes $p to you too, so" || echo "$p is closed to you, so") chmod cannot go inside"
    elif [[ ! -r $p || ! -x $p ]]; then more=1; fi                          # it opens by then, but for now nobody can look inside
  elif [[ $rec && ! ( -r $p && -x $p ) ]]; then skip=$p; _owl_fails "you may not look inside $p"; fi
}
_owl_through() { # path : does it lead through a folder that is closed by then, by way of a link or ..?
  local d=$1 f
  while [[ $d == */* ]]; do
    d=${d%/*}; for f in "${!shut[@]}"; do [[ ${d:-/} -ef $f ]] && { _owl_fails "${shut[$f]} is closed by then, so chmod cannot reach $1"; return 0; }; done
  done
  return 1
}
_owl_stuck() { # something you could change, but not written to either: a read-only disk, or a file locked with chattr
  [[ ! -w $p && $t != l ]] && (( EUID == 0 || u == EUID && m & 0200 )) && why="$p cannot be changed: its disk is read-only, or the file is locked"
}
_owl_member() { [[ $groups ]] || groups=" $(command id -G) "; [[ $groups == *" $1 "* ]]; }   # are you in this group?
_owl_can() { # the number of a right, from capabilities(7). Has root got it? 0 yes, 1 only for what belongs to its container, 2 no
  local k v w
  while read -r k v; do [[ $k == CapBnd: ]] && break; done 2>/dev/null </proc/self/status
  [[ $k == CapBnd: ]] && (( ! (16#$v >> $1 & 1) )) && return 2
  read -r k v w 2>/dev/null </proc/self/uid_map && [[ "$k $v $w" != '0 0 4294967295' ]] && return 1
  return 0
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
  local w open= mode= modeopt= only= opts words=() mc=() rec= follow=H here=$PWD groups= theirs=0 their= odd= me=$EUID mask=$(( 8#$(umask) )) order=() ino old
  local -A val=() shut=() now=() done=() same=() odds=() first=() path=()
  [[ $root ]] && me=0 mask=$(( mask | 022 ))                                # sudo adds 022 to the umask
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
  w=${opts//[!hD]/}; w=${w: -1}; opts=${opts//[hD]/}$w; w=${opts//[!HLP]/}    # the last one counts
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
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; echo 1 > old/c.log; ln -s ../b.log old/link.log; ln -s a.log link; ln -s nowhere lost; echo x > 'my file'; cp a.log tool; chmod 4755 tool; chmod 0 closed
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
  if [[ $rec && $t == d ]] && ! [[ -r $p && -x $p ]]; then
    if (( ! me )); then (( EUID )) && more=1
    else
      skip=$p; if [[ -r $p ]]; then _owl_empty "$p" || _owl_fails "you may not look inside $p"; else _owl_fails "you may not look inside $p"; return; fi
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
  if (( me && u != me )); then [[ $uid$gid || $drop ]] && { (( theirs++ )) || their=$p; }; return; fi
  if (( me )); then
    [[ $nu == "$u" ]] || { (( gives++ )) || note+=("only root may give files to someone else, so $cmd will refuse"); last=fail; return; }
    [[ $ng == "$g" ]] || _owl_member "$ng" || { (( gives++ )) || note+=("you are not in that group, so $cmd will refuse"); last=fail; return; }
    [[ $t != [dl] && ! $drop ]] && (( m & 02000 )) && ! _owl_member "$g" && { why="$p belongs to a group you are not in"; return; }
  fi
  [[ $nu != "$u" || $ng != "$g" || $drop ]] || { [[ $link ]] || like[$sig]=-; return; }
  _owl_stuck && return
  _owl_shows; chg+=("$show")
  if [[ $nu == "$u" && $ng == "$g" ]]; then what='permissions on'
  elif [[ $nu == "$u" ]]; then what='the group of'; elif [[ $ng == "$g" ]]; then what='the owner of'; else what='the owner and group of'; fi
  _owl_mark; [[ $link || $drop ]] || like[$sig]=$what
  [[ $drop ]] && { (( dropped++ )) || drops=$show; }
}

_owl_change_owner() { # for chown, and for chgrp with group set
  _owl_load chmod || return; needs=checked
  local w opts uid= gid= from= from_u= from_g= rec= follow=P groups= theirs=0 their= gives=0 dropped=0 drops= me=$EUID
  local -A val=()
  [[ $root ]] && me=0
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
  _owl_enough; _owl_walk _owl_chown_one "${args[@]}"; [[ $why ]] && return
  _owl_others
  _owl_dropped
}
_owl_chown() { local group=; _owl_change_owner "$@"; }
END_OF_THIS_PART
cat > "$1/cp.bash" <<'END_OF_THIS_PART' || return
# cp: copies files and folders
# kind: 1
# options: -f, -i, -r, -R, -a, -p, -v, -n, -d, --force, --interactive, --recursive, --archive, --verbose, --no-clobber, --preserve,
#     --preserve=mode
# declined: -b, -H, -l, -L, -P, -s, -S .bak, -t old, -T, -u, -x, -Z, --backup, --parents, --link, --symbolic-link, --update,
#     --no-preserve=mode, --remove-destination, --attributes-only, --reflink, --sparse=never, --no-dereference, --dereference,
#     --one-file-system, --strip-trailing-slashes, --suffix=.bak, --target-directory=old, --no-target-directory, --context
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ cp a.log c.log
#   creates 1 file: c.log
#   $ cp a.log b.log
#   overwrites 1 file (11 B): b.log
#   $ cp a.log b.log old
#   overwrites 1 file (2 B): old/a.log
#   creates 1 file: old/b.log
#   $ cp -n a.log b.log
#   b.log exists, so -n leaves it alone
#   $ cp old new
#   old is a folder, so cp skips it without -r
#   $ cp -r old new
#   creates 1 file and 1 folder: new  new/a.log
#   $ cp -r old old/sub
#   no preview: this copies a folder into itself
#   $ cp a.log a.log
#   a.log and a.log are the same file
#   $ cp nofile old
#   nofile does not exist
#   $ cp a.log nofolder/
#   nofolder/ is not a folder, so cp will refuse
#   $ cp -u a.log b.log
#   no preview: -u is not covered yet

_owl_cp() {
  _owl_load mv && _owl_words "$@" && _owl_only firRapvnd '--force|--interactive|--recursive|--archive|--verbose|--no-clobber|--preserve' 'bHlLPstTuSxZ' || return
  _owl_has f force && needs=either; _owl_place cp
}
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
  [[ $from && ! -r $from && ! $root ]] && { _owl_fails "you may not read $from, so dd will stop"; return; }
  [[ $to ]] || { [[ $sync ]] && last=maybe; [[ -d $from && ! $none ]] && last=fail; return 0; }
  if [[ -L $to ]]; then [[ -e $to ]] || { why="$to is a broken link"; return; }; to=$(realpath -- "$to"); to=${to#"$PWD"/}; fi
  if [[ -b $to ]]; then i=($(lsblk -dno SIZE,MODEL -- "$to" 2>/dev/null)); warn+=("writes over the disk $to (${i[*]:-size unknown})")
  elif [[ -c $to || -p $to ]]; then [[ $sync ]] && last=maybe
  elif [[ -d $to ]]; then _owl_fails "$to is a folder, so dd will stop"
  elif [[ $part ]]; then why="writing into part of a file is not covered yet"
  elif [[ -e $to && $from -ef $to ]]; then why="dd would read and write the same file"
  elif [[ -e $to ]]; then over+=("$to")
  elif [[ $to != */* || -d ${to%/*}/ ]]; then make+=("$to")
  else _owl_fails "there is no folder ${to%/*}, so dd will stop"; fi
  [[ -d $from && ! $none ]] && _owl_fails "$from is a folder, so dd has nothing to copy"
}
END_OF_THIS_PART
cat > "$1/find.bash" <<'END_OF_THIS_PART' || return
# find: looks for files, and deletes them with -delete
# kind: 1
# options: -delete, -name '*.log', -iname '*.LOG', -path './*', -ipath './*', -regex '.*log', -iregex '.*LOG', -type f, -xtype l,
#     -lname x, -ilname x, -size +1k, -perm 644, -user root, -group root, -uid 0, -gid 0, -newer a.log, -anewer a.log,
#     -cnewer a.log, -mtime +1, -atime +1, -ctime +1, -mmin +1, -amin +1, -cmin +1, -used 1, -inum 1, -samefile a.log,
#     -fstype ext4, -maxdepth 1, -mindepth 1, -depth, -prune, -empty, -print, -print0, -printf x, -not -name x, -nouser, -nogroup
# declined: -exec rm {} +, -execdir rm {} +, -ok rm {} +, -fprint x, -fprint0 x, -fprintf x y, -fls x, -ls, -quit, -links 1,
#     -xtype f, -true, -false, -readable, -writable, -executable, -L, -H, -follow, -files0-from x
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub; echo x > old/c.txt
# examples:
#   $ find . -name a.log -delete
#   deletes 1 file (10 B): a.log
#   $ find old -type d -delete
#   deletes 1 folder: old/sub
#   folders that still hold other files stay
#   $ find old -name sub -delete
#   deletes 1 folder: old/sub
#   $ find . -name nothing -delete
#   $ find nofolder -delete
#   nofolder does not exist
#   $ find . -name a.log
#   $ find . -name a.log -exec rm {} +
#   no preview: -exec runs or writes something for each match
#   $ find . -prune -delete
#   find refuses -prune together with -delete
#   $ find old/c.txt -delete
#   deletes 1 file (2 B): old/c.txt
#   $ find . -name b.log -delete -quit
#   no preview: -quit together with -delete is not covered yet

_owl_find() { # looks with the same words, but writes down a name wherever the real one would delete it
  (( $# )) || return
  local w x= run=() roots=() real=() list=() del_it= bad= prune= deep= empty_too= links= mix= only_files= started= late= able= t s p q full stay=; local -A gone=() near=()
  for w in "$@"; do
    _owl_expand "$w" || return
    for w in "${reply[@]}"; do
      if [[ $x ]]; then                                                  # this word belongs to the one before it
        [[ $x == -type && $w == f && ! $del_it ]] && only_files=1
        [[ $x == -xtype ]] && if [[ $w == l ]]; then links=1; else bad='-xtype'; fi
        [[ $x == -printf ]] || run+=("$w"); x=; continue
      fi
      [[ $w == -?* || $w == [\(\),!] ]] && started=1; [[ $started ]] || roots+=("$w")
      [[ $del_it ]] && case $w in                                        # find reports an error when it looks at a file that is gone
        -delete | -empty | -*able | -type | -xtype | -*lname | -size | -perm | -user | -group | -[ug]id | -no* | -newer* | -[acm]newer | -[acm]time | -[acm]min | -used | -inum | -samefile | -fstype | -context) late=1 ;;
      esac
      case $w in
        -exec* | -ok* | -fprint* | -fls) why="$w runs or writes something for each match"; return ;;
        -delete) del_it=1; run+=('(' -depth -printf '%y\t%s\t%p\0' ')'); continue ;;
        -print | -print0 | -ls) [[ $w == -ls && $del_it ]] && bad='-ls'; run+=(-printf ''); continue ;;                               # their output would mix with ours
        -printf) x=$w; run+=(-printf ''); continue ;;
        -true | -false) [[ $del_it ]] && bad="$w after -delete" ;;         # find may then skip the deleting altogether
        -readable | -writable | -executable) able=$w ;;                  # for a link, these ask about the file it points to
        -quit | -links | -L | -H | -D | -follow | -files0-from) bad=$w ;; # these depend on what is already gone, or go through links
        -prune) prune=1 ;; -depth | -d) deep=1 ;; -empty) empty_too=1 ;;
        '!' | -not | -o | -or | ,) mix=1 ;;
        -name | -iname | -path | -ipath | -wholename | -iwholename | -regex | -iregex | -lname | -ilname | -type | -xtype | -size | -perm | -user | -group | -uid | -gid) x=$w ;;
        -newer* | -[acm]newer | -[acm]time | -[acm]min | -used | -inum | -samefile | -fstype | -context | -regextype | -maxdepth | -mindepth) x=$w ;;
      esac
      run+=("$w")
    done
  done
  [[ $del_it ]] || { last=unknown; return; }; args=("${roots[@]:-.}")
  [[ $x ]] && { _owl_fails "find needs one more word after $x"; return; }
  [[ $mix && $links ]] && bad='-xtype'; [[ $mix && $empty_too ]] && bad='-empty with "or" or "not"'
  [[ $able && ( $mix || ! $only_files ) ]] && bad="$able without -type f"
  [[ $bad ]] && { why="$bad together with -delete is not covered yet"; return; }
  [[ $prune && ! $deep ]] && { _owl_fails "find refuses -prune together with -delete"; return; }
  for p in "${roots[@]}"; do [[ -e $p || -L $p ]] || _owl_missing "$p"; done
  if (( ${#roots[@]} > 1 )); then
    readarray -d '' -t real < <(realpath -mz -- "${roots[@]}" 2>/dev/null)
    for p in "${!real[@]}"; do for q in "${!real[@]}"; do
      [[ $p != "$q" && "${real[p]%/}/" == "${real[q]%/}"/* ]] && { why="${roots[p]} is also part of ${roots[q]} here"; return; }
    done; done
  fi
  while IFS=$'\t' read -r -d '' t s p; do
    [[ $p ]] || { more=1 last=fail; continue; }
    (( ${#list[@]} >= BASHOWL_LIMIT )) && { more=1; break; }
    [[ $p == . || ${gone[$p]} ]] && continue
    [[ $p =~ (^|/)\.\.?/*$ || $p == */ && -L ${p%"${p##*[!/]}"} ]] && { last=fail; continue; }    # find cannot delete ./ or link/
    if [[ $t == d ]]; then                                               # a folder only goes once it is empty
      full=; while IFS= read -r -d '' q; do [[ ${gone[$q]} ]] || { full=1; break; }; done < <(find "$p" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
      [[ $full ]] && { stay=1; continue; }
    fi
    list+=("$p"); kind[$p]=$t; size[$p]=$s; gone[$p]=1
  done < <(find "${run[@]}" 2>/dev/null || printf 'x\t0\t\0')
  [[ $stay ]] && _owl_fails "folders that still hold other files stay"
  if [[ $empty_too && ! $only_files ]]; then
    for p in "${list[@]}"; do                                            # -empty also matches a folder that find has just emptied
      q=${p%/*}; [[ $p != */* || $q == . || ${gone[$q]} || ${near[$q]} ]] && continue; near[$q]=1
      full=; while IFS= read -r -d '' t; do [[ ${gone[$q/$t]} ]] || { full=1; break; }; done < <(find "$q/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null)
      [[ $full ]] || { why="$q would become empty on the way, and -empty may match it then"; return; }
    done
  fi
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

_owl_git() {
  (( $# )) || { last=fail; return; }
  local g=(git -c core.fsmonitor=false -c core.pager=cat -c core.quotepath=false) sub=$1 a b p k=(); shift
  last=unknown needs=folder unnamed=1                                # git decides by itself which files it changes
  [[ $sub == @(clean|reset|checkout|restore|branch) ]] || return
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
      _owl_has '' hard || return; _owl_only q '--hard|--quiet' || return
      (( ${#args[@]} > 1 )) && return
      [[ " $* " == *' -- '[^\ ]* ]] && { _owl_fails "git reset --hard takes no files"; return; }
      b=${args[0]:-HEAD}; "${g[@]}" rev-parse -q --verify "$b^{commit}" &>/dev/null || { _owl_fails "$b is not a commit here"; return; }
      while IFS=$'\t' read -r _ _ p; do chg+=("$p"); done < <("${g[@]}" diff --no-renames --no-ext-diff --no-textconv --numstat "$b" 2>/dev/null)
      what='throws away changes in'; a=$("${g[@]}" rev-list --count "$b..HEAD" 2>/dev/null)
      (( a )) && warn+=("drops $a commit$( (( a > 1 )) && echo s) from this branch") ;;
    checkout | restore)
      if [[ $sub == checkout ]]; then [[ " $* " == ' -- '* || " $* " == ' . '* ]] || return; _owl_only '' '' || return
      else _owl_only W '--worktree' 'Ssp' || return; fi
      (( ${#args[@]} )) || return
      "${g[@]}" ls-files --error-unmatch -- "${args[@]}" &>/dev/null || { _owl_fails "git does not know all of these names, so it changes nothing"; return; }
      while IFS=$'\t' read -r _ _ p; do chg+=("$p"); done < <("${g[@]}" diff --relative --no-renames --no-ext-diff --no-textconv --numstat -- "${args[@]}" 2>/dev/null); what='throws away changes in' ;;
    branch)
      _owl_has D '' || return
      for b in "${args[@]}"; do
        a=$("${g[@]}" rev-list --count "$b" --not --exclude="refs/heads/$b" --all 2>/dev/null) || { _owl_fails "there is no branch $b"; continue; }
        if (( a )); then warn+=("$b has $a commit$( (( a > 1 )) && echo s) that exist nowhere else"); else note+=("$b is fully merged, nothing is lost"); fi
      done ;;
  esac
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
    builtin kill -0 "$p" 2>/dev/null || [[ $root ]] || note+=("it belongs to another user, so this needs sudo")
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
  local a t c w x f i=-1 n new made=0 bits parents opts path=() rest mc=(); local -A val=() done=(); local real=()
  _owl_all "$@" && _owl_options pvZm: 'parents/p verbose/v mode/m: context/Z::' "${reply[@]}" || return
  [[ ${val[Z]} ]] && { why="--context=${val[Z]} is not covered yet"; return; }
  (( ${#args[@]} )) || { last=fail; return; }
  bits=$(( 0777 & ~8#$(umask) )) parents=$(( bits | 0300 ))
  if [[ $opts == *m* ]]; then
    _owl_mode "${val[m]}" || { _owl_fails "${val[m]:-an empty word} is not a mode, so mkdir will refuse"; return; }
    _owl_adjust 511 1 $(( 8#$(umask) )); bits=$new
  fi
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
      [[ $c == . ]] && { (( x == ${#path[@]} - 1 )) && [[ $opts != *p* ]] && _owl_fails "$a exists already"; continue; }
      [[ -e $f$c || -L $f$c ]] && { _owl_fails "$f$c is not a folder"; break; }
      _owl_hidden "$f$c" && return
      w=${real[i]}; for rest in "${path[@]:x+1}"; do                       # the full path of this step
        [[ $rest == .. ]] && { why="$a leads back out of a folder that is not there yet"; return; }; [[ $rest && $rest != . ]] && w=${w%/*}
      done
      if [[ ! ${done[$w]} ]]; then
        (( x < ${#path[@]} - 1 )) && [[ $opts != *p* ]] && { _owl_fails "there is no folder $f$c"; break; }
        t=${w%/*}; t=${done[$t]}; if [[ $t && ! $root ]] && (( EUID && (t & 0300) != 0300 )); then _owl_fails "you may not change what is in ${f%/} by then"; break; fi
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
  _owl_adjust 438 0 $(( 8#$(umask) )); (( new <= 0777 )) || { _owl_fails "$cmd takes only r, w and x in a mode"; return 1; }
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
  if (( EUID )) && [[ ! $root ]]; then make=("${make[@]:0:n}"); _owl_fails "only root may make a device"; return; fi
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
  [[ $sudo && $set && $opts == *[pt]* && ( $opts == *t* || ! ${val[p]} ) ]] && { why="sudo may leave TMPDIR out"; return; }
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
# options: -f, -i, -n, -v, --force, --interactive, --no-clobber, --verbose
# declined: -b, -S .bak, -t old, -T, -u, -Z, --backup, --suffix=.bak, --target-directory=old, --no-target-directory, --update,
#     --context, --strip-trailing-slashes, --exchange, --no-copy, --debug
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub; echo x > old/a.log
# examples:
#   $ mv a.log c.log
#   moves a.log to c.log
#   $ mv a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   $ mv a.log b.log old
#   moves 2 items to old/
#   overwrites 1 file (2 B): old/a.log
#   $ mv -n a.log b.log
#   b.log exists, so -n leaves it alone
#   $ mv -i a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   it will ask before overwriting
#   $ mv old old/sub
#   old cannot go inside itself, so mv will refuse
#   $ mv a.log nofolder/
#   nofolder/ is not a folder, so mv will refuse
#   $ mv nofile old
#   nofile does not exist
#   $ mv a.log a.log
#   a.log and a.log are the same file
#   $ mv -u a.log b.log
#   no preview: -u is not covered yet

_owl_place() { # cp|mv : works out where each source lands
  local verb=$1 n=${#args[@]} s bare t f d p dest real dir skip rec= keep= into= src keys=() real_src=() at=0 k here odd= asks= inter=; local -A seen=() copied=() gone=() above=() landed=()
  (( n < 2 )) && { last=fail; return; }
  dest=${args[n-1]}; src=("${args[@]:0:n-1}")
  _owl_has '[rRa]' recursive && rec=1; _owl_has '' archive && rec=1; [[ -d $dest ]] && into=1
  for f in "${flags[@]}"; do                                             # the last of -i and -n decides, and for mv also -f
    case $f in
      --interactive) inter=1 keep= ;; --no-clobber) keep=1 inter= ;; --force) [[ $verb == mv ]] && inter= keep= ;; --*) ;;
      *) f=${f//[!fin]/}; [[ $verb == cp ]] && f=${f//f/}; case ${f: -1} in i) inter=1 keep= ;; n) keep=1 inter= ;; f) inter= keep= ;; esac ;;
    esac
  done
  if [[ ! $into && ( ${#src[@]} -gt 1 || $dest == */ ) ]]; then
    if [[ ${#src[@]} -eq 1 && -d ${src[0]} && ! -L ${src[0]} && ( $verb == mv || $rec ) ]]; then dest=${dest%/}; else _owl_fails "$dest is not a folder, so $verb will refuse"; return; fi
  fi
  if [[ ! $into && $dest == */* && ! -d ${dest%/*}/ ]]; then _owl_fails "there is no folder ${dest%/*}, so $verb will refuse"; return; fi
  if (( ${#src[@]} > 1 )); then _owl_once "${src[@]}" "$dest/." || return; real_src=("${keys[@]}"); here=$(builtin pwd -P); fi
  for s in "${src[@]}"; do
    k=${real_src[at++]}
    if [[ ! -e $s && ! -L $s ]]; then
      f=$k; while [[ $f == */* ]]; do [[ ${landed[$f]} ]] && { why="$s may be there by then"; return; }; f=${f%/*}; done
      _owl_missing "$s"; continue
    fi
    bare=${s%"${s##*[!/]}"}                                              # without slashes at the end
    [[ $bare == . || $bare == .. || $bare == */. || $bare == */.. ]] && { why="copying or moving $s is not covered yet"; return; }
    if [[ $k ]]; then                                                    # the names before this one have been moved or copied by now
      [[ $odd ]] && ! _owl_plain "$s" "$k" && { why="$s goes through a link or .., and what comes before it may be gone by then"; return; }
      [[ ${above[$k]} ]] && { why="$s overlaps with something that moves first"; return; }
      f=$k; while [[ $f == */* ]]; do
        f=${f%/*}; [[ ${gone[$f]} ]] && { why="$s overlaps with something that moves first"; return; }
        [[ ${landed[$f]} ]] && { why="$s is inside ${landed[$f]}, which changes first"; return; }
      done
    fi
    t=$dest; if [[ $into ]]; then t=${dest%/}/${bare##*/}; fi
    dir=; [[ -d $s && ! -L $bare ]] && dir=1
    if [[ $verb == cp && ! $rec && -d $s ]] && { [[ $dir || $s == */ ]] || ! _owl_has d; }; then
      _owl_fails "$s is a folder, so cp skips it without -r"; continue
    fi
    if [[ $verb == cp && ! -e $s && ! $rec ]] && ! _owl_has d; then _owl_fails "$s is a broken link, so cp cannot copy it"; continue; fi
    if [[ ${seen[$t]} ]]; then                                           # an earlier name already landed here
      f=${seen[$t]}; _owl_once "$s" "$f" || return
      if (( ${#reply[@]} == 1 )); then
        p=${s%/*} d=${f%/*}; p=${p%"${p##*[!/]}"} d=${d%"${d##*[!/]}"}      # link//x is behind the link too
        [[ $verb == cp && ! $dir && $s != "$f" && ( $s == */* && -L $p || $f == */* && -L $d ) ]] && { why="$s is $f again, through a link"; return; }
        if [[ $verb == cp ]]; then note+=("$s comes up twice, so cp copies it once"); else _owl_fails "$s has moved already, so mv cannot find it"; fi
      elif [[ $keep && ( $verb == mv || ! $dir ) ]]; then _owl_leaves "$t exists by then"
      elif [[ $dir && -d $f && ! -L $f ]]; then why="two folders would both become $t"; return
      else [[ $inter && ( $verb == mv || ! $dir ) ]] && asks=1; _owl_fails "two sources share the name ${t##*/}, so $verb will refuse the second"; fi
      continue
    fi
    if [[ -e $t && $s -ef $t ]]; then
      if [[ $keep && ! ( $verb == cp && $dir && -L $t ) ]]; then
        [[ $verb == cp && $dir && $n -gt 2 ]] && { why="copying $s onto itself is not covered yet"; return; }
        _owl_leaves "$t exists"; continue
      fi
      _owl_same || { [[ $why ]] && return; [[ $inter && $verb == mv && $s == */ && -L $bare ]] && asks=1; _owl_fails "$s and $t are the same file"; continue; }
    fi
    if [[ $verb == mv && ! $keep && ! -e $s && -L $t ]]; then              # a broken link, which -ef knows nothing about
      _owl_once "$s" "$t" || return
      (( ${#reply[@]} == 1 )) && { _owl_fails "$s and $t are the same file"; continue; }
    fi
    [[ $inter && ( -e $t || -L $t ) && ( $verb == mv || ! $dir ) ]] && asks=1
    if [[ $dir ]]; then
      real=$(realpath -m -- "$s"); p="a file"; [[ -L $t ]] && p="a link"
      if [[ "$(realpath -m -- "$t")/" == "$real"/* && ! -L $t ]]; then
        [[ $verb == cp ]] && { why="this copies a folder into itself"; return; }
        [[ $verb == mv ]] && { _owl_fails "$s cannot go inside itself, so mv will refuse"; continue; }
      fi
      if [[ $verb == cp ]]; then
        [[ -L $t || -e $t && ! -d $t ]] && { _owl_fails "$t is $p, so cp will refuse"; continue; }
        p=$s skip=; [[ $p == -* ]] && p=./$p; _owl_under "$p"
        for f in "${found[@]}"; do
          [[ $skip && $f == "$skip"/* ]] && continue
          d=${f#"$p"}; d=${d#"${d%%[!/]*}"}
          if [[ $d && ${kind[$f]} == d && ${copied[$real/$d]} ]]; then       # cp copies a folder it was given by name only once
            _owl_fails "$f was already copied to ${copied[$real/$d]}, so cp refuses to copy it again"; skip=$f; continue
          fi
          [[ -r $f || -L $f ]] || { why="you may not read $f"; return; }
          d=${t%/}/$d; d=${d%/}
          if [[ ${kind[$f]} == d ]]; then
            if [[ ! -e $d ]]; then make+=("$d"); kind[$d]=d; elif [[ ! -d $d ]]; then why="a file is in the way of a folder"; return; fi
          elif [[ -d $d && ! -L $d ]]; then why="a folder is in the way of a file"; return
          elif [[ -L $d ]]; then why="$d is a link"; return
          elif [[ -e $d ]]; then [[ $inter ]] && asks=1; [[ $keep ]] || over+=("$d")
          else make+=("$d"); fi
        done
        copied[$real]=$t
      else
        [[ $keep && ( -e $t || -L $t ) ]] && { _owl_leaves "$t exists"; continue; }
        [[ -L $t || -e $t && ! -d $t ]] && { _owl_fails "$t is $p, so mv will refuse to replace it with a folder"; continue; }
        [[ -e $t ]] && ! _owl_empty "$t" && { _owl_fails "$t already exists and is not empty, so mv will refuse"; continue; }
        moved+=("$s" "$t")
      fi
    elif [[ $s == */ ]]; then why="$s is a link with a slash at the end"; return
    elif [[ $keep && ( -e $t || -L $t ) ]]; then _owl_leaves "$t exists"; continue
    elif [[ -d $t && ! -L $t ]]; then _owl_fails "$t is a folder, so $verb will refuse"; continue
    elif [[ -e $t || -L $t ]]; then
      if [[ $verb == mv ]]; then over+=("$t"); moved+=("$s" "$t")
      elif [[ -L $t && ( ! -e $t || -L $s ) ]]; then why="$t is a link"; return
      elif [[ -L $t && ! $root && ! -w $t ]] && _owl_has f force; then     # cp -f can't open the file behind the link, so it deletes the link
        note+=("$t is a link to a file you may not change, so -f replaces the link"); over+=("$t")
      else p=$t; [[ -L $t ]] && { note+=("$t is a link, so the file it points to changes"); p=$(realpath -- "$t"); p=${p#"$PWD"/}; }; over+=("$p"); fi
    elif [[ $verb == mv ]]; then moved+=("$s" "$t")
    else make+=("$t"); fi
    [[ $verb == cp && ! -d $s && ! -r $s && ! -L $s ]] && { why="you may not read $s"; return; }
    seen[$t]=$s
    [[ $k ]] && landed[${real_src[n-1]}/${bare##*/}]=$t
    if [[ $k && $verb == mv ]]; then
      [[ $dir || -L $bare ]] && odd=1
      for f in "$k" "${real_src[n-1]}/${bare##*/}"; do gone[$f]=1; while [[ $f == */* ]]; do f=${f%/*}; above[${f:-/}]=1; done; done
    fi
  done
  [[ $asks ]] && note+=("it will ask before overwriting")
}
_owl_leaves() { note+=("$1, so -n leaves it alone"); [[ $last == fail ]] || last=maybe; }    # coreutils 9.2 to 9.4 call this an error
_owl_same() { # s and t lead to the same file: does mv or cp go on anyway? It can, when one of them is only a link to it
  _owl_once "$s" "$t" && (( ${#reply[@]} == 2 )) || return
  if [[ $verb == cp ]]; then [[ -L $s && -L $t ]] && { [[ $rec ]] || _owl_has d; }
  else [[ -L $t || -L $bare && ! -d $t && "$(realpath -- "$s")" != "$(realpath -- "$t")" ]]; fi
}
_owl_mv() { needs=folder; _owl_words "$@" && _owl_only fivn '--force|--interactive|--verbose|--no-clobber' 'btTuSZ' && _owl_place mv; }
_owl_mv_allowed() {
  local p d i
  for (( i = n[4]; i < ${#moved[@]}; i += 2 )); do                       # a folder that changes place must itself be writable
    p=${moved[i]} d=${moved[i+1]}; p=${p%"${p##*[!/]}"} d=${d%"${d##*[!/]}"}; [[ $p == */* ]] || p=./$p; [[ $d == */* ]] || d=./$d
    [[ -d $p && ! -L $p && ! -w $p && ! ${p%/*}/ -ef ${d%/*}/ ]] && { why="you may not move ${p#./}, because it is read-only"; return; }
  done
  _owl_has f force || for p in "${over[@]:n[1]}"; do [[ -w $p ]] || { note+=("$p is read-only, so mv will ask first"); break; }; done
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
#     --interactive=never, --dir, --verbose, --one-file-system, --preserve-root, --no-preserve-root
# declined: --interactive=no, --recurs
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/empty; echo x > 'my file'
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
#   $ rm $(ls)
#   no preview: $(ls) is only known once it runs

_owl_rm() {
  _owl_words "$@" && _owl_only fiIrRdv '--force|--recursive|--interactive|--dir|--verbose|--one-file-system|--preserve-root|--no-preserve-root' || return
  local p l here odd= lap= rec= stay= sys=() todo=() ask= force= at=0 keys=(); local -A gone=() dirs=()
  _owl_has '[rR]' recursive && rec=1
  for p in "${flags[@]}"; do                                             # the last of -f, -i and -I decides
    case $p in
      --interactive | --interactive=always) ask=all force= ;; --interactive=once) ask=once force= ;; --interactive=never) ask=never ;;
      --interactive=*) why="$p is not covered yet"; return ;; --force) ask= force=1 ;; --*) ;;
      *) p=${p//[!fiI]/}; case ${p: -1} in f) ask= force=1 ;; i) ask=all force= ;; I) ask=once force= ;; esac ;;
    esac
  done
  (( ${#args[@]} )) || [[ $force ]] || last=fail
  for p in "${args[@]}"; do
    if [[ $p =~ ^/+$ ]]; then
      warn+=("this is your entire system")
      if [[ ! $rec ]]; then _owl_fails "$p is a folder, so rm skips it without -r"
      elif [[ "${flags[*]}" =~ .*(--no-preserve-root|--preserve-root) && ${BASH_REMATCH[1]} == --no* ]]; then todo+=("$p")
      else _owl_fails "rm refuses to delete $p itself"; fi
      continue
    fi
    l=${p%"${p##*[!/]}"}
    [[ -d $p && ! $rec && $force && ( $l == @(.|*/.) || ( $p == */ && -L $l ) ) ]] && _owl_has d dir && { why="$p with -d and -f ends differently in different versions of rm"; return; }
    [[ -e $p && $force && $l == *[!./]*/@(.|..) ]] && for l in "${todo[@]}"; do [[ -d $l && ! -L $l ]] && { why="$p may be gone by then, and rm refuses it only if it is still there"; return; }; done
    [[ -e $p ]] && case ${p%"${p##*[!/]}"} in . | .. | */. | */..) _owl_fails "rm refuses to delete $p"; continue ;; esac
    if [[ -d $p && ! -L $p ]]; then                                      # link/ too: rm empties its folder and keeps the link
      if [[ $rec ]]; then
        [[ -n $HOME && $p -ef $HOME ]] && warn+=("this is your whole home folder")
        [[ $p =~ ^/+[^/]+/*$ ]] && sys+=("$p")
        todo+=("$p")
      elif _owl_has d dir; then if _owl_empties "$p"; then todo+=("$p"); else _owl_fails "$p is not empty, so rm refuses it"; fi
      else _owl_fails "$p is a folder, so rm skips it without -r"; fi
    elif [[ -e $p || -L $p ]]; then todo+=("$p")
    elif [[ ! $force ]]; then _owl_missing "$p"; fi
  done
  for p in "${todo[@]}"; do l=${p%"${p##*[!/]}"}; [[ $p == */ && -L $l ]] && stay=$l; done
  [[ $stay ]] && (( ${#args[@]} > 1 )) && { why="$stay is a link with a slash at the end, next to other names"; return; }
  [[ $rec ]] || flat=1; _owl_under "${todo[@]}"; flat=
  if [[ $stay ]]; then
    [[ -r $stay/ && -w $stay/ && -x $stay/ ]] || { why="you may not change what is in $stay"; return; }
    found=("${found[@]:1}"); note+=("$stay is a link: with a slash at the end, rm empties its folder and keeps the link")
    [[ $force ]] || last=fail
  elif (( ${#todo[@]} > 1 )); then
    _owl_once "${todo[@]}" || return
    local -A all=(); (( ${#reply[@]} < ${#todo[@]} )) && lap=1; for p in "${keys[@]}"; do all[${p:-/}]=1; done; [[ ${all[/]} ]] && lap=1
    at=0; gone=() here=$(builtin pwd -P); for p in "${keys[@]}"; do      # deleted already, so rm reports an error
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
  del+=("${found[@]}")
  (( ${#sys[@]} )) && warn+=("includes top-level system folders: ${sys[*]:0:6}")
  p=                                                                     # questions come first: only three notes fit on screen
  if [[ $ask == once ]]; then [[ $rec || ${#args[@]} -gt 3 ]] && (( ${#args[@]} )) && p="it will ask once before deleting" asks=1
  elif [[ $ask == all ]] && (( ${#todo[@]} )); then p="it will ask before deleting"; fi
  [[ $p ]] && note=("${note[@]:0:n[6]}" "$p" "${note[@]:n[6]}")
  [[ $force || $ask == @(all|never) ]] || asks=${asks:-0}                   # then it still asks about read-only files
}
_owl_empties() { # folder : is it empty once the names in todo are gone? rm works through its names in order
  local q d same=()
  while (( at < ${#todo[@]} )); do
    q=${todo[at++]}; q=${q%"${q##*[!/]}"}; [[ $q == */* ]] || q=./$q
    d=${q%/*}; d=${d:-/}; dirs[$d]=1 gone[$d/${q##*/}]=1
  done
  for d in "${!dirs[@]}"; do [[ $d -ef $1 ]] && same+=("$d"); done
  (( ${#same[@]} )) || { _owl_empty "$1"; return; }
  while IFS= read -r -d '' q; do
    for d in "${same[@]}"; do [[ ${gone[$d/$q]} ]] && continue 2; done; return 1
  done < <(find "$1/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null || printf '/\0')
}
_owl_rm_allowed() { # will rm ask about read-only files?
  local p d i ro=()
  for p in "${del[@]:n[0]}"; do
    [[ ${kind[$p]} == l ]] && continue
    [[ ${kind[$p]} == d && ! -r $p ]] && { why="you may not look inside ${p#./}"; return; }
    [[ -w $p ]] || ro+=("${p#./}")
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
cat > "$1/sed.bash" <<'END_OF_THIS_PART' || return
# sed: changes text, and with -i the files themselves
# kind: 1
# options: -i, -i.bak, -n, -E, -r, -s, -u, -z, -e s/x/y/, --in-place, --in-place=.bak, --expression s/x/y/, --expression=s/x/y/,
#     --quiet, --silent, --regexp-extended, --separate, --unbuffered, --null-data
# declined: -f script, -l 5, -b, --file=script, --line-length=5, --posix, --debug, --follow-symlinks, --sandbox, --binary
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; printf 'port=80\nhost=old\n' > app.conf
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
#   creates 1 file: app.conf.bak
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i 1d app.conf
#   changes 1 line in 1 file: app.conf
#     - port=80
#   $ sed -i s/nothing/x/ app.conf
#   $ sed s/old/new/ app.conf
#   $ sed -i s/a/b/ nofile
#   nofile does not exist
#   $ sed -i s/a/b/ old
#   old is not a regular file, so sed stops there
#   $ sed -i s/a app.conf
#   no preview: sed would report an error, or the script touches other files
#   $ sed -i s/GET/PUT/ a.log a.log
#   no preview: a.log comes up twice here
#   $ sed -i 1q a.log b.log
#   no preview: a script with q may stop before the last file

_owl_sed() {
  (( $# )) || { last=fail; return; }; needs=folder
  local w f in_place= script= want= suffix= opts=() files=() d l n b keys=() i=0; local -A seen=()
  for w in "$@"; do
    _owl_expand "$w" || return
    for f in "${reply[@]}"; do
      if [[ $want ]]; then opts+=("$f"); want= script=1
      elif [[ $f == --in-place ]]; then in_place=1
      elif [[ $f == --in-place=* ]]; then in_place=1 suffix=${f#*=}
      elif [[ $f == -e || $f == --expression ]]; then opts+=(-e); want=1
      elif [[ $f == --expression=* ]]; then opts+=("$f"); script=1
      elif [[ $f =~ ^-([nErsuz]*)i(.*)$ ]]; then in_place=1 suffix=${BASH_REMATCH[2]}; [[ ${BASH_REMATCH[1]} ]] && opts+=("-${BASH_REMATCH[1]}")
      elif [[ $f =~ ^-[nErsuz]+$ || $f == --@(quiet|silent|regexp-extended|separate|unbuffered|null-data) ]]; then opts+=("$f")
      elif [[ $f == -?* ]]; then why="$f is not covered yet"; return
      else files+=("$f"); fi
    done
  done
  [[ $script ]] || { opts+=(-e "${files[0]}"); script=${#files[@]} files=("${files[@]:1}"); }    # without -e the first name is the script, read after all options
  [[ $in_place ]] || { last=unknown; return; }; [[ $script ]] && (( ${#files[@]} )) || return
  [[ $suffix == *[*/]* ]] && { why="a backup name with * or / is not covered yet"; return; }
  sed --sandbox "${opts[@]}" </dev/null &>/dev/null || { why="sed would report an error, or the script touches other files"; return; }
  for f in "${opts[@]}"; do                                              # q and Q end sed for the files after this one too
    [[ $f =~ [qQ][[:space:]]*([0-9\;\}#]|$|$'\n') ]] || continue
    (( ${#files[@]} > 1 )) && { why="a script with q may stop before the last file"; return; }; [[ ${BASH_REMATCH[1]} == [0-9] ]] && last=maybe
  done
  args=("${files[@]}") what='the text of'; _owl_once "${files[@]:0:60}" || return
  for f in "${files[@]:0:60}"; do
    b=${keys[i++]}
    [[ ${seen[$b]} || $suffix && ${seen[$b$suffix]} ]] && { why="$f comes up twice here"; return; }
    seen[$b]=1; [[ $suffix ]] && seen[$b$suffix]=1
    [[ -e $f ]] || { _owl_missing "$f"; continue; }
    [[ -f $f ]] || { _owl_fails "$f is not a regular file, so sed stops there"; break; }
    [[ -r $f ]] || { why="you may not read $f"; return; }
    d=./; [[ $f == */* ]] && d=${f%/*}/; (( EUID )) && [[ ! $root && ! -w $d ]] && { why="you may not change what is in ${d%/}"; return; }
    if [[ $suffix ]]; then b=$f$suffix; if [[ -d $b ]]; then why="$b is a folder"; return; elif [[ -e $b ]]; then over+=("$b"); else make+=("$b"); fi; fi
    [[ -L $f ]] && { note+=("$f is a link; sed -i replaces it with a real file"); over+=("$f"); continue; }
    (( $(stat -c %s -- "$f") > 2000000 )) && { why="$f is too big to preview"; return; }
    type -P diff >/dev/null || { why="this needs diff, from the diffutils package"; return; }
    readarray -t d < <(diff --text --old-line-format='<%L' --new-line-format='>%L' --unchanged-line-format= -- "$f" <(sed --sandbox "${opts[@]}" -- "$f" 2>/dev/null))
    n=0
    for l in "${d[@]}"; do
      if [[ $l == '<'* ]]; then (( n++ )); [[ $sample || ${#old[@]} -gt 0 ]] || old=("${l#<}")
      elif [[ $l == '>'* ]]; then [[ $sample || ${#new[@]} -gt 0 ]] || new=("${l#>}"); fi
    done
    (( n )) || n=${#d[@]}; (( n )) || continue
    sample=1; chg+=("$f"); lines=$(( lines + n ))
  done
  (( ${#files[@]} > 60 )) && more=1
}
END_OF_THIS_PART
cat > "$1/tar.bash" <<'END_OF_THIS_PART' || return
# tar: packs and unpacks archives. Only unpacking is previewed: making one shows nothing yet
# kind: 1
# options: -x, -v, -p, -a, -z, -j, -J, -f a.tar, -C old, --extract, --get, --verbose, --gzip, --bzip2, --xz, --zstd,
#     --auto-compress, --file=a.tar, --directory=old
# declined: -k, -O, -m, -c, -t, -r, -u, -A, --strip-components=1, --overwrite, --keep-old-files, --to-stdout, --exclude=x, --list,
#     --create, --one-top-level
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; tar cf a.tar a.log b.log; rm b.log; echo 'GET / 500' > a.log
# examples:
#   $ tar -xf a.tar
#   overwrites 1 file (10 B): a.log
#   creates 1 file: b.log
#   $ tar xf a.tar
#   overwrites 1 file (10 B): a.log
#   creates 1 file: b.log
#   $ tar -xf a.tar -C old
#   creates 2 files: old/a.log  old/b.log
#   $ tar xf a.tar a.log
#   no preview: unpacking only some files is not covered yet
#   $ tar xf nofile
#   nofile does not exist
#   $ tar xf a.tar -C nofolder
#   there is no folder nofolder, so tar will stop
#   $ tar tf a.tar
#   $ tar -xkf a.tar
#   no preview: -k is not covered yet
#   $ tar xf *.tgz
#   nothing matches *.tgz
#   $ tar --extract --file=a.tar --directory=old
#   creates 2 files: old/a.log  old/b.log

_owl_into() { if [[ $dir == . || $1 == /* ]]; then dir=$1; else dir=${dir%/}/$1; fi; }    # each -C starts from the one before it
_owl_tar() {
  (( $# )) || { last=fail; return; }; needs=folder
  local all=() w f= dir=. x= i=0 bundle c e
  for w in "$@"; do _owl_expand "$w" || return; all+=("${reply[@]}"); done
  while (( i < ${#all[@]} )); do
    w=${all[i]}; (( i++ ))
    case $w in
      --extract | --get) x=1 ;; --file=*) f=${w#*=} ;; --directory=*) _owl_into "${w#*=}" ;;
      --file) f=${all[i]}; (( i++ )) ;; --directory) _owl_into "${all[i]}"; (( i++ )) ;;
      --verbose | --gzip | --bzip2 | --xz | --auto-compress | --zstd) ;;
      --*) why="${w%%=*} is not covered yet"; return ;;
      *)
        if [[ $w == -?* ]]; then bundle=${w#-}; elif (( i == 1 )); then bundle=$w; else why="unpacking only some files is not covered yet"; return; fi
        while [[ $bundle ]]; do
          c=${bundle:0:1}; bundle=${bundle:1}
          case $c in
            x) x=1 ;; v | z | j | J | a | p) ;;
            f | C) if [[ $w == -* && $bundle ]]; then e=$bundle; bundle=; else e=${all[i]}; (( i++ )); fi; if [[ $c == f ]]; then f=$e; else _owl_into "$e"; fi ;;
            c | t | r | u | d | A)                              # making or listing an archive, not unpacking one
              if [[ $x || $bundle == *x* || " ${all[*]:i} " == *\ -@(x|-extract|-get)* ]]; then why="tar with two jobs at once is not covered yet"; else last=unknown; fi; return ;;
            *) why="-$c is not covered yet"; return ;;
          esac
        done ;;
    esac
  done
  [[ $x && $f ]] || return; args=("$f")
  [[ -f $f ]] || { _owl_missing "$f"; return; }
  [[ -d $dir ]] || { _owl_fails "there is no folder $dir, so tar will stop"; return; }
  if [[ $dir == . ]]; then c=; else c=${dir%/}/; fi
  while IFS= read -r e; do
    (( ${#make[@]} + ${#over[@]} >= BASHOWL_LIMIT )) && { more=1; break; }
    [[ $e == ./ || $e == . ]] && continue; e=${e#./}
    [[ $e == /* || $e == *'../'* ]] && { why="the archive has unusual paths in it"; return; }
    w=$c${e%/}
    if [[ $e == */ ]]; then
      if [[ ! -e $w ]]; then make+=("$w"); kind[$w]=d; elif [[ ! -d $w ]]; then why="a file is in the way of a folder"; return; fi
    elif [[ -d $w && ! -L $w ]]; then why="a folder is in the way of a file"; return
    elif [[ -e $w || -L $w ]]; then over+=("$w"); else make+=("$w"); fi
  done < <(tar -tf "$f" --force-local --quoting-style=literal 2>/dev/null)
  args+=("${make[@]}" "${over[@]}")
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
    (( i++ )); [[ $a == - ]] && continue                                              # this means the output, mostly the terminal
    if [[ $opts == *h* ]]; then
      f=$a fresh=; [[ -e $a || -L $a ]] || { _owl_hidden "$a" && return; [[ $opts == *c* ]] || _owl_missing "$a"; continue; }
    elif [[ $opts == *c* && ! -e $a ]]; then _owl_hidden "$a" && return; _owl_blocked "$a"; continue
    elif [[ -e $a && ! -L $a ]]; then f=$a fresh=                          # the same as _owl_target says, but faster
    else _owl_target "$a" "${real[i]}" || { [[ $why ]] && return; continue; }; fi
    if [[ $fresh ]]; then [[ ${made[${real[i]}]} ]] || make+=("$f"); made[${real[i]}]=1; continue; fi
    if (( EUID )) && [[ ! $root ]]; then
      if [[ $opts == *h* && -L $f ]]; then w=; [[ $(stat -c %u -- "$f") == "$EUID" ]] && w=1; elif [[ -O $f ]]; then w=1; else w=; [[ $both && -w $f ]] && w=1; fi
      [[ $w ]] || { _owl_fails "$f belongs to someone else, so touch will refuse it"; continue; }
    fi
    if [[ ! -w $f && ! -L $f && ! $sudo ]] && (( ! EUID || 8#$(stat -c %a -- "$f") & 0200 )); then why="$f cannot be changed: its disk is read-only, or the file is locked"; return; fi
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
    elif [[ ! -w $f && ! $sudo ]]; then why="you may not change $f"; return
    else
      read -r ino old m g <<< "${facts[j++]}"; m=$(( 8#$m ))
      if (( m & 06000 )); then                                            # Linux takes these bits away, even when the length stays the same
        _owl_load chmod || return; w=3; [[ ! $root ]] && (( EUID )) || { _owl_can 4; w=$?; }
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
  mkdir "$1/rules" && file_rules "$1/rules" && file_engine > "$1/engine.bash" && file_loader > "$1/bashowl.bash" || return 1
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
  for f in bashowl.so engine.bash bashowl.bash; do   # replace each file in one step: open shells may be using it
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
