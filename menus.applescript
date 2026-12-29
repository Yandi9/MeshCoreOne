on run argv
  set out to ""
  tell application "System Events" to tell process (item 1 of argv)
    repeat with b in menu bar items of menu bar 1
      set out to out & linefeed & (name of b)
      try
        repeat with m in menu items of menu 1 of b
          set out to out & linefeed & "  " & (name of m)
          try
            repeat with s in menu items of menu 1 of m
              set out to out & linefeed & "    " & (name of s)
            end repeat
          end try
        end repeat
      end try
    end repeat
  end tell
  return out
end run
