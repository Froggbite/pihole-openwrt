/*
 * as-pihole: run a command as the "pihole" user.
 *
 * Pi-hole's scripts drop root privileges with util-linux "setpriv", which
 * OpenWrt does not package. This helper does the same job for them:
 *   as-pihole command [args...]
 * Run as root, it switches to pihole's uid, gid and groups, then execs the
 * command. Run as pihole already (e.g. from inside FTL), it just execs.
 *
 * SPDX-License-Identifier: EUPL-1.2
 */
#include <errno.h>
#include <grp.h>
#include <pwd.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char *argv[])
{
	struct passwd *pw;

	if (argc < 2) {
		fprintf(stderr, "usage: %s command [args...]\n", argv[0]);
		return 2;
	}

	pw = getpwnam("pihole");
	if (!pw) {
		fprintf(stderr, "as-pihole: user \"pihole\" does not exist\n");
		return 1;
	}

	if (geteuid() == 0) {
		if (initgroups(pw->pw_name, pw->pw_gid) != 0 ||
		    setgid(pw->pw_gid) != 0 ||
		    setuid(pw->pw_uid) != 0) {
			fprintf(stderr, "as-pihole: cannot switch to user pihole: %s\n",
				strerror(errno));
			return 1;
		}
		/* Refuse to continue if root could be regained */
		if (pw->pw_uid != 0 && (setuid(0) == 0 || geteuid() == 0)) {
			fprintf(stderr, "as-pihole: privilege drop did not stick\n");
			return 1;
		}
	} else if (geteuid() != pw->pw_uid) {
		fprintf(stderr, "as-pihole: must be run as root or as pihole\n");
		return 1;
	}

	execvp(argv[1], &argv[1]);
	fprintf(stderr, "as-pihole: cannot run %s: %s\n", argv[1], strerror(errno));
	return 127;
}
