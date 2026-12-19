#!/bin/sh
# Print the commit that last changed line $1 of file $2 ("-" reads the file name from stdin)
line="${1:-}"
if [ "${2:-}" = "-" ]; then
  IFS= read -r file || file=""
else
  file="${2:-}"
fi
case "$line" in
"" | *[!0-9]*)
  printf 'Invalid line number\n' >&2
  exit 2
  ;;
esac
hash=$(git blame -p -L"$line",+1 -- "$file" 2>/dev/null | head -n1 | cut -d' ' -f1 || true)
case "$hash" in
"" | 00000000*) printf 'Not committed yet\n' ;;
*) git show --no-patch --format='%h (%an: %ar): %s' "$hash" ;;
esac
