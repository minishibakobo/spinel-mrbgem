#include <ruby.h>
static VALUE call(VALUE self, VALUE name) { return rb_funcall(self, rb_to_id(name), 0); }
void Init_stubborn(void) { rb_define_method(rb_cObject, "call_by_name", call, 1); }
