# Fast tests: all tests without the tag `slow`
test:
	crystal spec --tag '~slow' --verbose --order random

# All tests: the slow ones compile small programs, or run for some seconds
test-all:
	crystal spec --verbose --order random

# The examples are tests too
test-examples:
	crystal spec examples --verbose --order random

linter:
	crystal run lib/ameba/bin/ameba.cr

linter-fix:
	crystal run lib/ameba/bin/ameba.cr -- --fix

format-check:
	crystal tool format --check

format-apply:
	crystal tool format
