# Social feed

A virtualized feed with stable post identity, local like state, expandable text, and native profile/comment routes. Each PostCard owns its interaction state, so recycling a cell does not transfer likes or expansion to another post.

## Data

```json
{
  "posts": [
    {
      "id": "post-1", "authorId": "user-7", "author": "Maya Chen",
      "preview": "A morning walk along the coast.",
      "detail": "The trail starts just past the lighthouse. Bring a jacket!",
      "liked": false, "likeLabel": "Like · 24", "commentsLabel": "Comments · 3"
    },
    {
      "id": "post-2", "authorId": "user-9", "author": "Leo Park",
      "preview": "Our neighborhood garden is open.",
      "detail": "Drop by Saturday to help plant the spring beds.",
      "liked": true, "likeLabel": "Unlike · 12", "commentsLabel": "Comments · 2"
    }
  ]
}
```

## Template

```xml
<UI>
  <Component name="PostCard" props="post">
    <Column state="{liked: props.post.liked, likeLabel: props.post.likeLabel,
                    expanded: false, liking: false, error: null}"
            class="p-4 gap-3 bg-surface rounded-card">
      <Button bind-title="props.post.author" class="button-plain"
              on-press="navigate 'profile' with {id: props.post.authorId}" />
      <Text bind-text="props.post.preview" class="font-body text-primary" />
      <Button title="Show / hide details" class="button-plain"
              on-press="toggle expanded" />
      <Text show="expanded" bind-text="props.post.detail"
            class="font-body text-secondary" />
      <Row class="gap-2">
        <Button bind-title="likeLabel" class="button-plain"
                bind-enabled="not liking" on-press.busy="liking"
                on-press="
                  set error to null;
                  try
                    call feed.like with {id: props.post.id, liked: not liked} into result;
                    set liked to result.liked;
                    set likeLabel to result.likeLabel
                  catch failure
                    set error to failure.message
                  end
                " />
        <Button bind-title="props.post.commentsLabel" class="button-plain"
                on-press="navigate 'comments' with {postId: props.post.id}" />
      </Row>
      <Progress show="liking" label="Updating like" />
      <Text if="error != null" bind-text="error" class="font-body text-danger" />
    </Column>
  </Component>

  <List bind-items="data.posts" class="fill">
    <Item name="post" key="post.id">
      <PostCard bind-post="post" />
    </Item>
    <Empty>
      <Text text="No posts yet. Follow someone to get started."
            class="p-4 font-body text-secondary" />
    </Empty>
  </List>
</UI>
```

## Host integration

| Integration | Example values |
| --- | --- |
| `feed.like` | Input `{id: "post-1", liked: true}` → output `{liked: true, likeLabel: "Unlike · 25"}` |
| `profile` route | `{id: "user-7"}` |
| `comments` route | `{postId: "post-1"}` |

The service sets the requested like value rather than blindly toggling it. This example waits for success before updating its local like state; failures leave the old value intact. Like state is a session-local snapshot, so later data refreshes do not silently overwrite it.

The host loads additional pages and supplies the cumulative posts array through `session.updateData`; stable IDs preserve existing cards. This example has no invented scroll-to-end event. For likes changed elsewhere, choose an explicit host synchronization policy instead of assuming local initializers rerun.
