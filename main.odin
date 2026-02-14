package main

import "base:runtime"
import "core:fmt"
import "core:mem"
import win "core:sys/windows"

// TODO: Global for now
running: bool = true
bitmap_info: win.BITMAPINFO
bitmap_memory: ^win.VOID
bitmap_handle: win.HBITMAP
bitmap_device_context: win.HDC

win32_resize_dib_section :: proc(width, height: win.LONG) {
	// TODO: bulletproof this

	// Free previous handle
	if (bitmap_handle != nil) {
		win.DeleteObject(win.HGDIOBJ(bitmap_handle))
	}

	// Create bitmap device context if none
	if (bitmap_device_context == nil) {
		// TODO: Recreate under special circumstances
		bitmap_device_context = win.CreateCompatibleDC(nil)
	}

	bitmap_info.bmiHeader = {
		biSize        = size_of(bitmap_info.bmiHeader),
		biWidth       = width,
		biHeight      = height,
		biPlanes      = 1,
		biBitCount    = 32,
		biCompression = win.BI_RGB,
	}

	// TODO: Allocate ourselves?
	bitmap_handle = win.CreateDIBSection(
		hdc = bitmap_device_context,
		pbmi = &bitmap_info,
		usage = win.DIB_RGB_COLORS,
		ppvBits = &bitmap_memory,
		hSection = nil,
		offset = 0,
	)
}

win32_update_window :: proc(
	device_context: win.HDC,
	x, y, width, height: win.LONG,
) {
	win.StretchDIBits(
		hdc = device_context,
		xDest = x,
		yDest = y,
		DestWidth = width,
		DestHeight = height,
		xSrc = x,
		ySrc = y,
		SrcWidth = width,
		SrcHeight = height,
		lpBits = bitmap_memory^,
		lpbmi = &bitmap_info,
		iUsage = win.DIB_RGB_COLORS,
		rop = win.SRCCOPY,
	)
}

win32_main_window_callback :: proc "system" (
	window: win.HWND,
	message: win.UINT,
	w_param: win.WPARAM,
	l_param: win.LPARAM,
) -> win.LRESULT {
	context = runtime.default_context()
	result: win.LRESULT = 0

	switch message {
		case win.WM_CLOSE:
			// TODO: Handle with message
			running = false

		case win.WM_DESTROY:
			// TODO: Handle with error, recreate?
			running = false

		case win.WM_SIZE:
			client_rect: win.RECT
			win.GetClientRect(window, &client_rect)

			width := client_rect.right - client_rect.left
			height := client_rect.bottom - client_rect.top

			win32_resize_dib_section(width, height)
			win.OutputDebugStringW("WM_SIZE\n")

		case win.WM_ACTIVATEAPP:
			win.OutputDebugStringW("WM_ACTIVATEAPP\n")

		case win.WM_PAINT:
			paint: win.PAINTSTRUCT
			device_context := win.BeginPaint(window, &paint)


			x := paint.rcPaint.left
			y := paint.rcPaint.top
			width := paint.rcPaint.right - paint.rcPaint.left
			height := paint.rcPaint.bottom - paint.rcPaint.top

			win32_update_window(device_context, x, y, width, height)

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
		style         = win.CS_OWNDC | win.CS_HREDRAW | win.CS_VREDRAW, // TODO: Check later
		lpfnWndProc   = win32_main_window_callback,
		hInstance     = h_instance,
		lpszClassName = "SporkWindowClass",
	}

	// TODO: Logging
	if (win.RegisterClassW(&window_class) == 0) {
		return
	}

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

	// TODO: Logging
	if (window_handle == nil) {
		return
	}

	for running {
		message: win.MSG
		message_result := win.GetMessageW(&message, nil, 0, 0)

		// <= because INT and not BOOL, just in case
		if (message_result <= 0) {
			break
		}

		win.TranslateMessage(&message)
		win.DispatchMessageW(&message)
	}
}
