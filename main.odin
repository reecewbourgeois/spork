package main

import "core:fmt"
import "core:mem"
import win "core:sys/windows"

main_window_callback :: proc "system" (
	window: win.HWND,
	message: win.UINT,
	w_param: win.WPARAM,
	l_param: win.LPARAM,
) -> win.LRESULT {
	result: win.LRESULT = 0

	switch message {
		case win.WM_SIZE:
			win.OutputDebugStringW("WM_SIZE\n")
		case win.WM_DESTROY:
			win.OutputDebugStringW("WM_DESTROY\n")
		case win.WM_CLOSE:
			win.OutputDebugStringW("WM_CLOSE\n")
		case win.WM_ACTIVATEAPP:
			win.OutputDebugStringW("WM_ACTIVATEAPP\n")
		case win.WM_PAINT:
			paint: win.PAINTSTRUCT
			device_context := win.BeginPaint(window, &paint)

			x := paint.rcPaint.left
			y := paint.rcPaint.top
			height := paint.rcPaint.bottom - paint.rcPaint.top
			width := paint.rcPaint.right - paint.rcPaint.left

			win.PatBlt(device_context, x, y, width, height, win.WHITENESS)

			win.EndPaint(window, &paint)
		case:
			result = win.DefWindowProcW(window, message, w_param, l_param)
	}

	return result
}

main :: proc() {
	// ** BEGIN Watch for Memory Leaks ** //
	// Lets wrap the context allocator with a tracking allocator
	// This will track memory leaks from the context.allocator
	track_alloc: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track_alloc, context.allocator)
	context.allocator = mem.tracking_allocator(&track_alloc)
	defer {
		// At the end of the program, lets print out the results
		fmt.eprintf("\n")
		// Memory leaks
		for _, entry in track_alloc.allocation_map {
			fmt.eprintf("- %v leaked %v bytes\n", entry.location, entry.size)
		}
		// Double free etc.
		for entry in track_alloc.bad_free_array {
			fmt.eprintf("- %v bad free\n", entry.location)
		}
		mem.tracking_allocator_destroy(&track_alloc)
		fmt.eprintf("\n")

		// Free the temp_allocator so we don't forget it
		// The temp_allocator can be used to allocate temporary memory
		free_all(context.temp_allocator)
	}
	// ** END Watch for Memory Leaks ** //

	// ** BEGIN Define WinMain Parameters ** //

	// 1. Get hInstance
	// In Win32, the instance handle is just the base address of the module (the EXE).
	h_instance := win.HINSTANCE(win.GetModuleHandleW(nil))

	// 2. hPrevInstance
	// This has no meaning in modern Windows and is always nil.
	prev_instance: win.HINSTANCE = nil

	// 3. lpCmdLine
	// You can use Odin's built-in os.args for a slice of strings,
	// or call the Windows API if you want the raw string.
	cmd_line := win.GetCommandLineW()

	// 4. nCmdShow
	// Usually, you can just use SW_SHOWDEFAULT or SW_SHOWNORMAL.
	n_cmd_show: i32 = win.SW_SHOWDEFAULT

	// ** END Define WinMain Parameters ** //

	window_class: win.WNDCLASSW = {
		// TODO: Check later
		style         = win.CS_OWNDC | win.CS_HREDRAW | win.CS_VREDRAW,
		lpfnWndProc   = main_window_callback,
		hInstance     = h_instance,
		lpszClassName = "SporkWindowClass",
	}

	if (win.RegisterClassW(&window_class) != 0) {
		window_handle := win.CreateWindowExW(
			0,
			window_class.lpszClassName,
			"Spork",
			win.WS_OVERLAPPEDWINDOW | win.WS_VISIBLE,
			win.CW_USEDEFAULT,
			win.CW_USEDEFAULT,
			win.CW_USEDEFAULT,
			win.CW_USEDEFAULT,
			nil,
			nil,
			h_instance,
			nil,
		)

		if (window_handle != nil) {
			for {
				message: win.MSG
				message_result := win.GetMessageW(&message, nil, 0, 0)
				if (message_result > 0) {
					win.TranslateMessage(&message)
					win.DispatchMessageW(&message)
				} else {
					break
				}

			}
		} else {
			// TODO: Logging
		}

	} else {
		// TODO: Logging
	}
}
