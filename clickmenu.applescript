-- usage: clickmenu.applescript PROCESS TEXT  - clicks the first menu item, at any depth, whose name contains TEXT
on hunt(m, wanted, trail)
  tell application "System Events"
    repeat with i in menu items of m
      set n to ""
      try
        set n to name of i as text
      end try
      if n contains wanted then
        click i
        return trail & " > " & n
      end if
      try
        if (count of menus of i) > 0 then
          set found to my hunt(menu 1 of i, wanted, trail & " > " & n)
          if found is not "" then return found
        end if
      end try
    end repeat
  end tell
  return ""
end hunt
on run argv
  tell application "System Events" to tell process (item 1 of argv)
    set frontmost to true
    delay 1
    repeat with b in menu bar items of menu bar 1
      try
        set found to my hunt(menu 1 of b, item 2 of argv, name of b as text)
        if found is not "" then return "clicked " & found
      end try
    end repeat
  end tell
  return "no menu item named " & item 2 of argv
end run
