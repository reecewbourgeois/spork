package main

import "core:sys/windows"
import "core:fmt"
import "core:mem"

main_window_callback :: proc "system" (
	window: windows.HWND,
	message: windows.UINT,
	w_param: windows.WPARAM,
	l_param: windows.LPARAM,
) -> windows.LRESULT {
	result: windows.LRESULT = 0

	switch message {
	case windows.WM_SIZE:
		windows.OutputDebugStringW("WM_SIZE")
	case windows.WM_DESTROY:
		windows.OutputDebugStringW("WM_DESTROY")
	case windows.WM_CLOSE:
		windows.OutputDebugStringW("WM_CLOSE")
	case windows.WM_ACTIVATEAPP:
		windows.OutputDebugStringW("WM_ACTIVATEAPP")
	case:
		result = windows.DefWindowProcW(window, message, w_param, l_param)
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
	h_instance := windows.HINSTANCE(windows.GetModuleHandleW(nil))

	// 2. hPrevInstance
	// This has no meaning in modern Windows and is always nil.
	prev_instance: windows.HINSTANCE = nil

	// 3. lpCmdLine
	// You can use Odin's built-in os.args for a slice of strings,
	// or call the Windows API if you want the raw string.
	cmd_line := windows.GetCommandLineW()

	// 4. nCmdShow
	// Usually, you can just use SW_SHOWDEFAULT or SW_SHOWNORMAL.
	n_cmd_show: i32 = windows.SW_SHOWDEFAULT

	// ** END Define WinMain Parameters ** //

	window_class: windows.WNDCLASSW = {
		// TODO: Check later
		style         = windows.CS_OWNDC | windows.CS_HREDRAW | windows.CS_VREDRAW,
		lpfnWndProc   = main_window_callback,
		hInstance     = h_instance,
		lpszClassName = "SporkWindowClass",
	}
}
