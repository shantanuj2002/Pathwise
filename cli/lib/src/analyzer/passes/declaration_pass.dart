import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/ast_support.dart';
import '../ast/item_field_collector.dart';
import 'raw_facts.dart';

const _scaffoldNames = {'Scaffold', 'CupertinoPageScaffold'};

/// Collects class declarations (with screen-classification signals) and
/// string constants that routes may refer to.
class DeclarationPass extends RecursiveAstVisitor<void> {
  DeclarationPass(this.ctx, this.facts);

  final FileContext ctx;
  final FileFacts facts;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final name = node.namePart.typeName.lexeme;
    final superclass = node.extendsClause?.superclass;

    final methods = <String, OffsetRange>{};
    final fields = <String, String>{};
    for (final member in node.body.members) {
      if (member is MethodDeclaration) {
        methods[member.name.lexeme] = OffsetRange(member.offset, member.end);
        final returnType = member.returnType;
        if (member.isGetter && !member.isStatic && returnType != null) {
          fields[member.name.lexeme] = returnType.toSource();
        }
      } else if (member is FieldDeclaration) {
        _collectConstants(member.fields, className: name);
        final type = member.fields.type;
        if (!member.isStatic && type != null) {
          for (final variable in member.fields.variables) {
            fields[variable.name.lexeme] = type.toSource();
          }
        }
      }
    }

    final scaffold = _ScaffoldFinder();
    node.body.accept(scaffold);

    final stateWidget = stateWidgetOf(node);
    final reads = FieldReadCollector(ctx, node.body, (segments) {
      // In a State class, `widget.option.symbol` reads the widget's field.
      if (stateWidget != null) {
        return segments.first == 'widget' && segments.length >= 3
            ? (key: segments[1], skip: 2)
            : null;
      }
      return fields.containsKey(segments.first)
          ? (key: segments.first, skip: 1)
          : null;
    });
    node.body.accept(reads);

    facts.classes.add(ClassFact(
      name: name,
      location: ctx.location(node.namePart.typeName.offset),
      baseName: superclass?.name.lexeme,
      stateWidget: stateWidgetOf(node),
      hasScaffold: scaffold.found,
      methods: methods,
      fields: fields,
      fieldReads: {
        for (final e in reads.groups.entries) e.key: e.value.values.toList(),
      },
    ));
    super.visitClassDeclaration(node);
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    _collectConstants(node.variables, className: null);
    super.visitTopLevelVariableDeclaration(node);
  }

  void _collectConstants(VariableDeclarationList list,
      {required String? className}) {
    if (!list.isConst) return;
    for (final variable in list.variables) {
      final init = variable.initializer;
      if (init is SimpleStringLiteral) {
        final key = className == null
            ? variable.name.lexeme
            : '$className.${variable.name.lexeme}';
        facts.constants[key] = init.value;
      }
    }
  }
}

class _ScaffoldFinder extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final call = constructorCallOf(node);
    if (call != null &&
        call.constructorName == null &&
        _scaffoldNames.contains(call.typeName)) {
      found = true;
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final call = constructorCallOf(node);
    if (call != null && _scaffoldNames.contains(call.typeName)) found = true;
    super.visitInstanceCreationExpression(node);
  }
}
