#include "../../native/DragIndex.h"
#include <assert.h>
int main(void) {
    double centers[]={10,30,50,70};
    const char *ids[]={"a","b","c","d"};
    assert(shell_insertion_index(centers,ids,4,"a",1,60)==2);
    assert(shell_insertion_index(centers,ids,4,"d",1,20)==1);
    assert(shell_insertion_index(centers,ids,4,"b",1,-1)==0);
    assert(shell_insertion_index(centers,ids,4,"b",1,100)==3);
    assert(shell_insertion_index(centers,ids,4,"b",1,31)==1);
    assert(shell_insertion_index(centers,ids,4,"b",0,31)==2);
    assert(shell_insertion_index(centers,ids,4,"b",0,100)==4);
    assert(shell_insertion_index(centers,ids,0,"b",0,100)==0);
}
