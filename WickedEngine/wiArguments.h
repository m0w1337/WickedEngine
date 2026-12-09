#pragma once

#include <string>
#include <vector>

// This can be used to parse and retrieve startup/command arguments of the application
namespace wi::arguments
{
	void Parse(const wchar_t* args);
    void Parse(int argc, char *argv[]);
	bool HasArgument(const std::string& value);
	// Switches an argument on or off while the application runs (an in-game console): HasArgument answers with it from
	//	then on. Code that read the argument only once at the start keeps what it read. Can be called from any thread.
	void SetArgument(const std::string& value, bool enabled);
	// The arguments that are on now, sorted
	std::vector<std::string> GetArguments();
}
