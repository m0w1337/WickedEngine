#include "wiXInput.h"

#if __has_include(<xinput.h>)

#if defined(PLATFORM_WINDOWS_DESKTOP)
#include <xinput.h>
#pragma comment(lib,"xinput.lib")
#endif // PLATFORM_WINDOWS_DESKTOP

#ifdef PLATFORM_XBOX
#include <XInputOnGameInput.h>
using namespace XInputOnGameInput;
#endif // PLATFORM_XBOX

#include <atomic>
#include <chrono>
#include <thread>

namespace wi::input::xinput
{
	XINPUT_STATE controllers[4] = {};
	bool connected[arraysize(controllers)] = {};

	// XInputGetState on an empty slot enumerates the devices, with a lot of heap work. Asked every frame for every empty
	// slot, the main thread spent much of the frame there, and while other threads kept the process heap busy it waited
	// up to 30 ms. So empty slots are probed by a background thread about once per second, and only the slots with a
	// controller are read every frame.
	std::atomic<uint32_t> found_slots{ 0 }; // empty slots where the probe found a controller
	std::atomic<uint32_t> empty_slots{ (1u << arraysize(controllers)) - 1 };

	void ProbeEmptySlots()
	{
		for (;;)
		{
			const uint32_t empty = empty_slots.load(std::memory_order_relaxed);
			for (DWORD i = 0; i < arraysize(controllers); i++)
			{
				XINPUT_STATE state = {};
				if ((empty & (1u << i)) && XInputGetState(i, &state) == ERROR_SUCCESS)
				{
					found_slots.fetch_or(1u << i, std::memory_order_relaxed);
				}
			}
			std::this_thread::sleep_for(std::chrono::seconds(1));
		}
	}

	void Update()
	{
		static bool probing = false;
		if (!probing)
		{
			probing = true;
			std::thread(ProbeEmptySlots).detach();
		}
		const uint32_t found = found_slots.exchange(0, std::memory_order_relaxed);
		uint32_t empty = 0;
		for (DWORD i = 0; i < arraysize(controllers); i++)
		{
			controllers[i] = {};
			if (connected[i] || (found & (1u << i)))
			{
				connected[i] = XInputGetState(i, &controllers[i]) == ERROR_SUCCESS;
			}
			if (!connected[i])
			{
				empty |= 1u << i;
			}
		}
		empty_slots.store(empty, std::memory_order_relaxed);
	}

	int GetMaxControllerCount()
	{
		return arraysize(controllers);
	}
	constexpr float deadzone(float x)
	{
		if ((x) > -0.24f && (x) < 0.24f)
			x = 0;
		if (x < -1.0f)
			x = -1.0f;
		if (x > 1.0f)
			x = 1.0f;
		return x;
	}
	bool GetControllerState(wi::input::ControllerState* state, int index)
	{
		if (index < arraysize(controllers))
		{
			if (connected[index])
			{
				if (state != nullptr)
				{
					*state = wi::input::ControllerState();
					const XINPUT_STATE& xinput_state = controllers[index];

					// Retrieve buttons:
					for (int button = wi::input::GAMEPAD_RANGE_START + 1; button < wi::input::GAMEPAD_RANGE_END; ++button)
					{
						bool down = false;
						switch (button)
						{
						case wi::input::GAMEPAD_BUTTON_UP: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_DPAD_UP; break;
						case wi::input::GAMEPAD_BUTTON_LEFT: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_DPAD_LEFT; break;
						case wi::input::GAMEPAD_BUTTON_DOWN: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_DPAD_DOWN; break;
						case wi::input::GAMEPAD_BUTTON_RIGHT: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_DPAD_RIGHT; break;
						case wi::input::GAMEPAD_BUTTON_1: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_X; break;
						case wi::input::GAMEPAD_BUTTON_2: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_A; break;
						case wi::input::GAMEPAD_BUTTON_3: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_B; break;
						case wi::input::GAMEPAD_BUTTON_4: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_Y; break;
						case wi::input::GAMEPAD_BUTTON_5: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_LEFT_SHOULDER; break;
						case wi::input::GAMEPAD_BUTTON_6: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_RIGHT_SHOULDER; break;
						case wi::input::GAMEPAD_BUTTON_7: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_LEFT_THUMB; break;
						case wi::input::GAMEPAD_BUTTON_8: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_RIGHT_THUMB; break;
						case wi::input::GAMEPAD_BUTTON_9: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_BACK; break;
						case wi::input::GAMEPAD_BUTTON_10: down = xinput_state.Gamepad.wButtons & XINPUT_GAMEPAD_START; break;
						}

						if (down)
						{
							state->buttons |= 1 << (button - wi::input::GAMEPAD_RANGE_START - 1);
						}
					}

					// Retrieve analog inoputs:
					state->thumbstick_L = XMFLOAT2(deadzone((float)xinput_state.Gamepad.sThumbLX / 32767.0f), deadzone((float)xinput_state.Gamepad.sThumbLY / 32767.0f));
					state->thumbstick_R = XMFLOAT2(deadzone((float)xinput_state.Gamepad.sThumbRX / 32767.0f), -deadzone((float)xinput_state.Gamepad.sThumbRY / 32767.0f));
					state->trigger_L = (float)xinput_state.Gamepad.bLeftTrigger / 255.0f;
					state->trigger_R = (float)xinput_state.Gamepad.bRightTrigger / 255.0f;

				}

				return true;
			}
		}
		return false;
	}
	void SetControllerFeedback(const wi::input::ControllerFeedback& data, int index)
	{
		if (index < arraysize(controllers))
		{
			XINPUT_VIBRATION vibration = {};
			vibration.wLeftMotorSpeed = (WORD)(std::max(0.0f, std::min(1.0f, data.vibration_left)) * 65535);
			vibration.wRightMotorSpeed = (WORD)(std::max(0.0f, std::min(1.0f, data.vibration_right)) * 65535);
			XInputSetState((DWORD)index, &vibration);
		}
	}
}

#else
namespace wi::input::xinput
{
	void Update() {}
	int GetMaxControllerCount() { return 0; }
	bool GetControllerState(wi::input::ControllerState* state, int index) { return false; }
	void SetControllerFeedback(const wi::input::ControllerFeedback& data, int index) {}
}
#endif // __has_include(<xinput.h>)
