#include "include/cgit2_settings.h"

#include <git2/common.h>

int cgit2_set_search_path(int level, const char *path)
{
	return git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, level, path);
}

int cgit2_get_search_path(int level, git_buf *out)
{
	return git_libgit2_opts(GIT_OPT_GET_SEARCH_PATH, level, out);
}
