require_relative '../../test_helper'

class ModelSpecTest < Minitest::Test
  def test_initialize_with_symbol_keys
    spec = AIA::ModelSpec.new(name: 'gpt-4o', role: 'architect')
    assert_equal 'gpt-4o', spec.name
    assert_equal 'architect', spec.role
    assert_equal 1, spec.instance
    assert_equal 'gpt-4o', spec.internal_id
  end

  def test_initialize_with_string_keys
    spec = AIA::ModelSpec.new('name' => 'claude-3', 'role' => 'reviewer')
    assert_equal 'claude-3', spec.name
    assert_equal 'reviewer', spec.role
  end

  def test_initialize_defaults
    spec = AIA::ModelSpec.new
    assert_nil spec.name
    assert_nil spec.role
    assert_equal 1, spec.instance
    assert_nil spec.internal_id
  end

  def test_initialize_with_custom_instance_and_internal_id
    spec = AIA::ModelSpec.new(name: 'gpt-4o', instance: 3, internal_id: 'gpt-4o#3')
    assert_equal 3, spec.instance
    assert_equal 'gpt-4o#3', spec.internal_id
  end

  def test_to_h
    spec = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 2, internal_id: 'gpt-4o#2')
    h = spec.to_h
    assert_equal({ name: 'gpt-4o', role: 'coder', instance: 2, internal_id: 'gpt-4o#2', provider: nil }, h)
  end

  def test_to_s_with_role
    spec = AIA::ModelSpec.new(name: 'gpt-4o', role: 'architect')
    assert_equal 'gpt-4o=architect', spec.to_s
  end

  def test_to_s_without_role
    spec = AIA::ModelSpec.new(name: 'gpt-4o')
    assert_equal 'gpt-4o', spec.to_s
  end

  def test_to_s_with_nil_name
    spec = AIA::ModelSpec.new
    assert_equal '', spec.to_s
  end

  def test_equality
    a = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    b = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    assert_equal a, b
  end

  def test_inequality_different_name
    a = AIA::ModelSpec.new(name: 'gpt-4o')
    b = AIA::ModelSpec.new(name: 'claude-3')
    refute_equal a, b
  end

  def test_inequality_different_role
    a = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder')
    b = AIA::ModelSpec.new(name: 'gpt-4o', role: 'reviewer')
    refute_equal a, b
  end

  def test_inequality_different_instance
    a = AIA::ModelSpec.new(name: 'gpt-4o', instance: 1)
    b = AIA::ModelSpec.new(name: 'gpt-4o', instance: 2)
    refute_equal a, b
  end

  def test_inequality_with_non_model_spec
    spec = AIA::ModelSpec.new(name: 'gpt-4o')
    refute_equal spec, "gpt-4o"
    refute_equal spec, nil
    refute_equal spec, 42
  end

  def test_eql
    a = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    b = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    assert a.eql?(b)
  end

  def test_hash_equality
    a = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    b = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    assert_equal a.hash, b.hash
  end

  def test_hash_as_hash_key
    a = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    b = AIA::ModelSpec.new(name: 'gpt-4o', role: 'coder', instance: 1)
    h = { a => 'value' }
    assert_equal 'value', h[b]
  end

  def test_role_predicate_with_role
    spec = AIA::ModelSpec.new(name: 'gpt-4o', role: 'architect')
    assert spec.role?
  end

  def test_role_predicate_without_role
    spec = AIA::ModelSpec.new(name: 'gpt-4o')
    refute spec.role?
  end

  def test_role_predicate_with_empty_role
    spec = AIA::ModelSpec.new(name: 'gpt-4o', role: '')
    refute spec.role?
  end

  def test_duplicate_predicate_true
    spec = AIA::ModelSpec.new(name: 'gpt-4o', instance: 2)
    assert spec.duplicate?
  end

  def test_duplicate_predicate_false
    spec = AIA::ModelSpec.new(name: 'gpt-4o', instance: 1)
    refute spec.duplicate?
  end

  def test_ollama_provider_extraction
    spec = AIA::ModelSpec.new(name: 'ollama/llama3:latest')
    assert_equal 'llama3:latest', spec.name
    assert_equal 'ollama', spec.provider
    assert spec.local_provider?
  end

  def test_lms_provider_extraction
    spec = AIA::ModelSpec.new(name: 'lms/my-model')
    assert_equal 'my-model', spec.name
    assert_equal 'lms', spec.provider
    assert spec.local_provider?
  end

  def test_apfel_provider_extraction
    spec = AIA::ModelSpec.new(name: 'apfel/some-model')
    assert_equal 'some-model', spec.name
    assert_equal 'apfel', spec.provider
    assert spec.local_provider?
  end

  def test_no_provider_for_regular_models
    spec = AIA::ModelSpec.new(name: 'gpt-4o')
    assert_nil spec.provider
    refute spec.local_provider?
  end

  # Any prefix RubyLLM has registered is a provider — nothing is hardcoded.
  def test_registered_provider_prefix_extracted
    spec = AIA::ModelSpec.new(name: 'anthropic/claude-3')
    assert_equal 'claude-3', spec.name
    assert_equal 'anthropic', spec.provider
  end

  def test_unknown_prefix_not_extracted
    spec = AIA::ModelSpec.new(name: 'notaprovider/some-model')
    assert_equal 'notaprovider/some-model', spec.name
    assert_nil spec.provider
  end

  # Registry ids whose first segment is not a provider slug pass through
  # (dashes are not valid in provider slugs).
  def test_registry_id_with_slash_not_extracted
    spec = AIA::ModelSpec.new(name: 'meta-llama/llama-4-maverick')
    assert_equal 'meta-llama/llama-4-maverick', spec.name
    assert_nil spec.provider
  end

  # A bare provider name (no slash) selects that provider's default model —
  # the usual way to name an agent-CLI provider such as claude_code.
  def test_bare_provider_name_means_default_model
    spec = AIA::ModelSpec.new(name: 'ollama')
    assert_equal AIA::ModelSpec::DEFAULT_MODEL, spec.name
    assert_equal 'ollama', spec.provider
    assert spec.local_provider?
    assert_equal 'ollama', spec.internal_id
  end

  def test_use_provider_restores_a_bare_provider_name
    spec = AIA::ModelSpec.new(name: 'mistral')
    assert spec.bare_provider_name?

    spec.use_provider('ollama')

    assert_equal %w[ollama mistral], [spec.provider, spec.name]
    refute spec.bare_provider_name?
  end

  def test_use_provider_keeps_a_prefixed_name
    spec = AIA::ModelSpec.new(name: 'ollama/llama3')
    refute spec.bare_provider_name?

    spec.use_provider('lms')

    assert_equal %w[lms llama3], [spec.provider, spec.name]
  end

  def test_bare_unknown_name_untouched
    spec = AIA::ModelSpec.new(name: 'notaprovider')
    assert_equal 'notaprovider', spec.name
    assert_nil spec.provider
  end

  def test_explicit_provider_not_overridden
    spec = AIA::ModelSpec.new(name: 'ollama/llama3', provider: 'custom')
    assert_equal 'ollama/llama3', spec.name
    assert_equal 'custom', spec.provider
  end

  def test_accessors_are_mutable
    spec = AIA::ModelSpec.new(name: 'gpt-4o')
    spec.name = 'claude-3'
    spec.role = 'reviewer'
    spec.instance = 5
    spec.internal_id = 'claude-3#5'

    assert_equal 'claude-3', spec.name
    assert_equal 'reviewer', spec.role
    assert_equal 5, spec.instance
    assert_equal 'claude-3#5', spec.internal_id
  end
end
