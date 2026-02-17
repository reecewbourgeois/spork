package main

import "base:runtime"
import "core:fmt"
import "core:mem"
import win "core:sys/windows"


win32_offscreen_buffer :: struct {
	info:            win.BITMAPINFO,
	memory:          win.LPVOID,
	width:           win.LONG,
	height:          win.LONG,
	bytes_per_pixel: win.SIZE_T,
	pitch:           win.SIZE_T,
}

win32_window_dimension :: struct {
	width, height: win.LONG,
}

// TODO: Global for now
global_running: bool = true
global_backbuffer: win32_offscreen_buffer

win32_get_window_dimension :: proc(
	window: win.HWND,
) -> win32_window_dimension {
	client_rect: win.RECT
	win.GetClientRect(window, &client_rect)

	width := client_rect.right - client_rect.left
	height := client_rect.bottom - client_rect.top

	return {width = width, height = height}
}

win32_render_weird_gradient :: proc(
	buffer: win32_offscreen_buffer,
	x_offset, y_offset: win.LONG,
) {
	// Treat the rawptr as a pointer to an array of bytes
	row := ([^]u8)(buffer.memory)
	for y: win.LONG = 0; y < buffer.height; y += 1 {
		pixel_row := ([^]u32)(row)

		for x: win.LONG = 0; x < buffer.width; x += 1 {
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
		row = row[int(buffer.pitch):]
	}
}

win32_resize_dib_section :: proc(
	buffer: ^win32_offscreen_buffer,
	width, height: win.LONG,
) {
	// TODO: bulletproof this

	if (buffer.memory != nil) {
		win.VirtualFree(buffer.memory, 0, win.MEM_RELEASE)
	}

	buffer.width = width
	buffer.height = height
	buffer.bytes_per_pixel = 4

	buffer.info.bmiHeader = {
		biSize        = size_of(buffer.info.bmiHeader),
		biWidth       = buffer.width,
		biHeight      = -buffer.height, // Pixel rows go from top-left to bottom-left if negative
		biPlanes      = 1,
		biBitCount    = 32, // +8 bit padding for 4 byte alignment, RGB only needs 3 bytes
		biCompression = win.BI_RGB,
	}

	bitmap_memory_size :=
		buffer.bytes_per_pixel *
		(win.SIZE_T(buffer.width) * win.SIZE_T(buffer.height))
	buffer.memory = win.VirtualAlloc(
		lpAddress = nil,
		dwSize = bitmap_memory_size,
		flAllocationType = win.MEM_COMMIT,
		flProtect = win.PAGE_READWRITE,
	)

	buffer.pitch = win.SIZE_T(buffer.width) * buffer.bytes_per_pixel

	// TODO: Clear to black
}

win32_display_buffer_in_window :: proc(
	device_context: win.HDC,
	window_width, window_height: win.LONG,
	buffer: ^win32_offscreen_buffer,
	x, y, width, height: win.LONG,
) {
	// TODO: Aspect ratio correction

	win.StretchDIBits(
		hdc = device_context,
		xDest = 0,
		yDest = 0,
		DestWidth = window_width,
		DestHeight = window_height,
		xSrc = 0,
		ySrc = 0,
		SrcWidth = buffer.width,
		SrcHeight = buffer.height,
		lpBits = buffer.memory,
		lpbmi = &buffer.info,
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
			global_running = false

		case win.WM_DESTROY:
			// TODO: Handle with error, recreate?
			global_running = false

		case win.WM_ACTIVATEAPP:
			win.OutputDebugStringW("WM_ACTIVATEAPP\n")

		case win.WM_PAINT:
			paint: win.PAINTSTRUCT
			device_context := win.BeginPaint(window, &paint)

			x := paint.rcPaint.left
			y := paint.rcPaint.top
			width := paint.rcPaint.right - paint.rcPaint.left
			height := paint.rcPaint.bottom - paint.rcPaint.top

			dimensions := win32_get_window_dimension(window)
			win32_display_buffer_in_window(
				device_context,
				dimensions.width,
				dimensions.height,
				&global_backbuffer,
				x,
				y,
				width,
				height,
			)

			win.EndPaint(window, &paint)

		case win.WM_SYSKEYDOWN:
			fallthrough
		case win.WM_SYSKEYUP:
			fallthrough
		case win.WM_KEYDOWN:
			fallthrough
		case win.WM_KEYUP:
			virtual_key_code := w_param
			was_down := ((l_param & (1 << 30)) != 0)
			is_down := ((l_param & (1 << 31)) == 0)
			alt_was_down := ((l_param & (1 << 29)) != 0)

			// Keep Alt + F4 functionality
			if (alt_was_down && virtual_key_code == win.VK_F4) {
				global_running = false
				return result
			}

			if (virtual_key_code == 'W') {
				win.OutputDebugStringW("W Pressed\n")
			}

		case:
			result = win.DefWindowProcW(window, message, w_param, l_param)
	}

	return result
}

main :: proc() {
	//region Watch for Memory Leaks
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
	//endregion

	// In Win32, the instance handle is just the base address of the module (the EXE).
	h_instance := win.HINSTANCE(win.GetModuleHandleW(nil))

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

	win32_resize_dib_section(&global_backbuffer, 1280, 720)

	device_context := win.GetDC(window)
	x_offset, y_offset: i32 = 0, 0

	performance_frequency: win.LARGE_INTEGER 
	win.QueryPerformanceFrequency(&performance_frequency)

	last_counter: win.LARGE_INTEGER
	win.QueryPerformanceCounter(&last_counter)

	for global_running {

		message: win.MSG
		for win.PeekMessageW(&message, nil, 0, 0, win.PM_REMOVE) {
			if (message.message == win.WM_QUIT) {
				global_running = false
			}

			win.TranslateMessage(&message)
			win.DispatchMessageW(&message)
		}

		win32_render_weird_gradient(global_backbuffer, x_offset, y_offset)

		dimensions := win32_get_window_dimension(window)
		win32_display_buffer_in_window(
			device_context,
			dimensions.width,
			dimensions.height,
			&global_backbuffer,
			0,
			0,
			dimensions.width,
			dimensions.height,
		)

		x_offset += 1
		y_offset += 2

		end_counter: win.LARGE_INTEGER
		win.QueryPerformanceCounter(&end_counter)

		// TODO: Display counter
		counter_difference := end_counter - last_counter
		fps := performance_frequency / counter_difference

		fmt.println("FPS:", fps)

		last_counter = end_counter
	}
}
