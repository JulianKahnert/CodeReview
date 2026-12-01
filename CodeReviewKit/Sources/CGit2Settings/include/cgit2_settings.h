#ifndef CGIT2_SETTINGS_H
#define CGIT2_SETTINGS_H

#include <git2/buffer.h>

/**
 * `git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, level, path)`, spelled with named arguments.
 *
 * Swift cannot call a C variadic function at all, and `git_libgit2_opts` is the only way to
 * reach libgit2's configuration search paths — so the two calls this app makes are given a
 * fixed arity here, and nothing else lives in this target.
 *
 * @param level A `git_config_level_t` raw value.
 * @param path Directories separated by `GIT_PATH_LIST_SEPARATOR`; the empty string searches
 *             nowhere, and NULL restores libgit2's own guess.
 * @return 0 on success, a negative libgit2 status otherwise.
 */
int cgit2_set_search_path(int level, const char *path);

/**
 * `git_libgit2_opts(GIT_OPT_GET_SEARCH_PATH, level, out)` — what the search path is now.
 *
 * @param level A `git_config_level_t` raw value.
 * @param out A caller-owned buffer, disposed of with `git_buf_dispose`.
 * @return 0 on success, a negative libgit2 status otherwise.
 */
int cgit2_get_search_path(int level, git_buf *out);

#endif
