/* SPDX-License-Identifier: GPL-2.0 */
#ifndef EVASIVE_LIFECYCLE_H
#define EVASIVE_LIFECYCLE_H

/*
 * Header-only policy shared with the host unit test. Keep this independent of
 * kernel headers so tests can execute the exact transition/health decisions.
 */
enum evasive_lifecycle_state {
	EVASIVE_STATE_NEW = 0,
	EVASIVE_STATE_PREVALIDATING,
	EVASIVE_STATE_TRANSITIONING,
	EVASIVE_STATE_READY,
	EVASIVE_ERROR_REGISTRATION,
	EVASIVE_ERROR_PREVALIDATION,
	EVASIVE_ERROR_ENABLE,
	EVASIVE_ERROR_TRANSITION_TIMEOUT,
	EVASIVE_ERROR_TRANSITION_INCOMPLETE,
	EVASIVE_ERROR_PROBE_MISSING,
	EVASIVE_ERROR_PROBE_DISARMED,
	EVASIVE_ERROR_OPTIMIZED,
	EVASIVE_ERROR_ARM,
};

static inline int evasive_lifecycle_validate(int transition_complete,
					     int registered, int armed,
					     int optimized)
{
	if (!transition_complete)
		return EVASIVE_ERROR_TRANSITION_INCOMPLETE;
	if (!registered)
		return EVASIVE_ERROR_PROBE_MISSING;
	if (!armed)
		return EVASIVE_ERROR_PROBE_DISARMED;
	if (optimized)
		return EVASIVE_ERROR_OPTIMIZED;
	return EVASIVE_STATE_READY;
}

#ifdef __KERNEL__
static inline const char *evasive_lifecycle_state_name(int state)
{
	switch (state) {
	case EVASIVE_STATE_NEW:
		return "new";
	case EVASIVE_STATE_PREVALIDATING:
		return "prevalidating";
	case EVASIVE_STATE_TRANSITIONING:
		return "transitioning";
	case EVASIVE_STATE_READY:
		return "ready";
	case EVASIVE_ERROR_REGISTRATION:
		return "registration-failed";
	case EVASIVE_ERROR_PREVALIDATION:
		return "prevalidation-failed";
	case EVASIVE_ERROR_ENABLE:
		return "enable-failed";
	case EVASIVE_ERROR_TRANSITION_TIMEOUT:
		return "transition-timeout";
	case EVASIVE_ERROR_TRANSITION_INCOMPLETE:
		return "transition-incomplete";
	case EVASIVE_ERROR_PROBE_MISSING:
		return "probe-missing";
	case EVASIVE_ERROR_PROBE_DISARMED:
		return "probe-disarmed";
	case EVASIVE_ERROR_OPTIMIZED:
		return "optimized-probe";
	case EVASIVE_ERROR_ARM:
		return "arm-failed";
	default:
		return "invalid";
	}
}
#endif

#endif
