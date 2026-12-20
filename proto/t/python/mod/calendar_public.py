# SPDX-License-Identifier: MIT
import calendar
import warnings

cal = calendar.LocaleHTMLCalendar(locale="C")
cal.cssclass_month_head = "heading"
print("heading" in cal.formatmonthname(2024, 1))
print("JANUARY" in calendar.__all__, "January" in calendar.__all__)
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(calendar.January == calendar.JANUARY, len(seen))
print(calendar.Day.__module__, calendar.JANUARY.__module__)
