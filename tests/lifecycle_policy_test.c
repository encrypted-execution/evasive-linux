// SPDX-License-Identifier: GPL-2.0
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>

#include "evasive_lifecycle.h"

int main(void)
{
	int transition_complete;
	int registered;
	int armed;
	int optimized;
	int combinations = 0;

	for (transition_complete = 0; transition_complete <= 1;
	     transition_complete++) {
		for (registered = 0; registered <= 1; registered++) {
			for (armed = 0; armed <= 1; armed++) {
				for (optimized = 0; optimized <= 1; optimized++) {
					int result = evasive_lifecycle_validate(
						transition_complete, registered, armed,
						optimized);
					int expected = EVASIVE_STATE_READY;

					combinations++;
					if (!transition_complete)
						expected = EVASIVE_ERROR_TRANSITION_INCOMPLETE;
					else if (!registered)
						expected = EVASIVE_ERROR_PROBE_MISSING;
					else if (!armed)
						expected = EVASIVE_ERROR_PROBE_DISARMED;
					else if (optimized)
						expected = EVASIVE_ERROR_OPTIMIZED;
					assert(result == expected);
				}
			}
		}
	}
	assert(combinations == 16);
	assert(evasive_lifecycle_validate(true, true, true, true) ==
	       EVASIVE_ERROR_OPTIMIZED);
	assert(evasive_lifecycle_validate(true, true, true, false) ==
	       EVASIVE_STATE_READY);
	puts("lifecycle policy: 16 exact state controls + optimized/unoptimized controls: PASS");
	return 0;
}
