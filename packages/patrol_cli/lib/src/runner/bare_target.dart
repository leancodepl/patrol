import 'package:args/args.dart';

/// The hidden flag a command gets in place of a `--target` with no value.
const pickTargetsFlag = 'pick-targets';

/// [args] with each `--target` that has no value replaced by
/// `--pick-targets`, for a command that has that flag. A `--target` has no
/// value when it is the last argument or an option follows it.
///
/// Runs before [parser] parses [args], since `package:args` takes the
/// argument after `--target` as its value, whatever it is. [parser] is the
/// top-level parser; the arguments of other commands stay unchanged.
List<String> markBareTargets(List<String> args, ArgParser parser) {
  final commandIndex = _commandIndex(args, parser);
  if (commandIndex == null) {
    return args;
  }
  final commandParser = parser.commands[args[commandIndex]];
  final target = commandParser?.options['target'];
  if (commandParser == null ||
      target == null ||
      !commandParser.options.containsKey(pickTargetsFlag)) {
    return args;
  }
  final targetNames = {
    '--${target.name}',
    for (final alias in target.aliases) '--$alias',
    if (target.abbr case final abbr?) '-$abbr',
  };

  final options = <String>[];
  var rest = const <String>[];
  var pick = false;
  for (var i = commandIndex + 1; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--') {
      rest = args.sublist(i);
      break;
    }
    if (targetNames.contains(arg)) {
      final value = i + 1 < args.length ? args[i + 1] : null;
      if (value == null || value.startsWith('-')) {
        pick = true;
        continue;
      }
    }
    options.add(arg);
    if (_takesNextArgument(arg, commandParser) && i + 1 < args.length) {
      options.add(args[++i]);
    }
  }
  return [
    ...args.take(commandIndex + 1),
    ...options,
    if (pick) '--$pickTargetsFlag',
    ...rest,
  ];
}

/// The index of the command name in [args], or null when there is none.
int? _commandIndex(List<String> args, ArgParser parser) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--') {
      return null;
    }
    if (!arg.startsWith('-')) {
      return i;
    }
    if (_takesNextArgument(arg, parser)) {
      i++;
    }
  }
  return null;
}

/// Whether [arg] is an option of [parser] whose value is the next argument.
bool _takesNextArgument(String arg, ArgParser parser) {
  final Option? option;
  if (arg.startsWith('--')) {
    option = arg.contains('=')
        ? null
        : parser.findByNameOrAlias(arg.substring(2));
  } else if (arg.length == 2) {
    option = parser.findByAbbreviation(arg.substring(1));
  } else {
    option = null;
  }
  return option != null && !option.isFlag;
}
