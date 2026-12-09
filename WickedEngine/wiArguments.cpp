#include "wiArguments.h"
#include "wiHelper.h"
#include "wiUnorderedSet.h"

#include <algorithm>
#include <sstream>
#include <iterator>
#include <shared_mutex>

namespace wi::arguments
{
	wi::unordered_set<std::string> params;
	// HasArgument is called from the jobs too, SetArgument changes the set while they run
	std::shared_mutex params_lock;

	void Parse(const wchar_t* args)
	{
		std::wstring from = args;
		std::string to;
		wi::helper::StringConvert(from, to);

		std::istringstream iss(to);

		std::unique_lock lock(params_lock);
		params =
		{
			std::istream_iterator<std::string>{iss},
			std::istream_iterator<std::string>{}
		};

	}

	void Parse(int argc, char *argv[])
    {
		std::unique_lock lock(params_lock);
		for (int i = 1; i < argc; i++)
		{
			params.insert(std::string(argv[i]));
		}
    }

	bool HasArgument(const std::string& value)
	{
		std::shared_lock lock(params_lock);
		return params.find(value) != params.end();
	}

	void SetArgument(const std::string& value, bool enabled)
	{
		std::unique_lock lock(params_lock);
		if (enabled)
		{
			params.insert(value);
		}
		else
		{
			params.erase(value);
		}
	}

	std::vector<std::string> GetArguments()
	{
		std::vector<std::string> result;
		{
			std::shared_lock lock(params_lock);
			result.assign(params.begin(), params.end());
		}
		std::sort(result.begin(), result.end());
		return result;
	}
}
