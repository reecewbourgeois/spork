package main

import "base:runtime"
import "core:fmt"
import "core:mem"
import win "core:sys/windows"

// TODO: Global for now
running: bool = true
bytes_per_pixel: win.SIZE_T : 4
bitmap_info: win.BITMAPINFO
bitmap_memory: win.LPVOID
bitmap_width: win.LONG
bitmap_height: win.LONG

render_weird_gradient :: proc(x_offset, y_offset: win.LONG) {
	pitch := win.SIZE_T(bitmap_width) * bytes_per_pixel
	// Treat the rawptr as a pointer to an array of bytes
	row := ([^]u8)(bitmap_memory)
	for y: win.LONG = 0; y < bitmap_height; y += 1 {
		pixel_row := ([^]u32)(row)

		for x: win.LONG = 0; x < bitmap_width; x += 1 {
			/*
        		In Windows (Little Endian), a u32 0x00RRGGBB 
           		is stored in memory as bytes: [BB, GG, RR, AA]
        	*/
			blue := u32(u8(x + x_offset))
			green := u32(u8(y + y_offset)) << 8
			red := u32(0) << 16
			alpha := u32(0) << 24

			pixel_row[x] = blue | green | red | alpha
		}

		// C eq: row += pitch
		row = row[int(pitch):]
	}
}

win32_resize_dib_section :: proc(width, height: win.LONG) {
	// TODO: bulletproof this

	if (bitmap_memory != nil) {
		win.VirtualFree(bitmap_memory, 0, win.MEM_RELEASE)
	}

	bitmap_width = width
	bitmap_height = height

	bitmap_info.bmiHeader = {
		biSize        = size_of(bitmap_info.bmiHeader),
		biWidth       = bitmap_width,
		biHeight      = -bitmap_height, // Pixel rows go from top-left to bottom if negative
		biPlanes      = 1,
		biBitCount    = 32, // +8 bit padding for 4 byte alignment, RGB only needs 3 bytes
		biCompression = win.BI_RGB,
	}

	bitmap_memory_size: win.SIZE_T =
		bytes_per_pixel *
		(win.SIZE_T(bitmap_width) * win.SIZE_T(bitmap_height))
	bitmap_memory = win.VirtualAlloc(
		lpAddress = nil,
		dwSize = bitmap_memory_size,
		flAllocationType = win.MEM_COMMIT,
		flProtect = win.PAGE_READWRITE,
	)

	// TODO: Clear to black
}

win32_update_window :: proc(
	device_context: win.HDC,
	client_rect: win.RECT,
	x, y, width, height: win.LONG,
) {
	window_width := client_rect.right - client_rect.left
	window_height := client_rect.bottom - client_rect.top

	win.StretchDIBits(
		hdc = device_context,
		xDest = 0,
		yDest = 0,
		DestWidth = window_width,
		DestHeight = window_height,
		xSrc = 0,
		ySrc = 0,
		SrcWidth = bitmap_width,
		SrcHeight = bitmap_height,
		lpBits = bitmap_memory,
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

			client_rect: win.RECT
			win.GetClientRect(window, &client_rect)

			win32_update_window(
				device_context,
				client_rect,
				x,
				y,
				width,
				height,
			)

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
		style         = win.CS_HREDRAW | win.CS_VREDRAW,
		lpfnWndProc   = win32_main_window_callback,
		hInstance     = h_instance,
		lpszClassName = "SporkWindowClass",
	}

	// TODO: Logging
	if win.RegisterClassW(&window_class) == 0 {
		return
	}

	window := win.CreateWindowExW(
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
	if window == nil {
		return
	}

	x_offset, y_offset: i32 = 0, 0
	for running {
		message: win.MSG
		for win.PeekMessageW(&message, nil, 0, 0, win.PM_REMOVE) {
			if (message.message == win.WM_QUIT) {
				running = false
			}

			win.TranslateMessage(&message)
			win.DispatchMessageW(&message)
		}

		render_weird_gradient(x_offset, y_offset)

		device_context := win.GetDC(window)
		client_rect: win.RECT
		win.GetClientRect(window, &client_rect)
		window_width := client_rect.right - client_rect.left
		window_height := client_rect.bottom - client_rect.top
		win32_update_window(
			device_context,
			client_rect,
			0,
			0,
			window_width,
			window_height,
		)
		win.ReleaseDC(window, device_context)

		x_offset += 1
	}
}
